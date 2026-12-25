import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { ImapFlow } from "npm:imapflow";
import { simpleParser } from "npm:mailparser";

const DEFAULT_CHATWORK_ROOM_ID = "443486810";
const BUCKET_NAME = "attachments";
const MAX_MESSAGES_PER_RUN = 10;

interface WhitelistRule {
  domain: string;
  chatworkRoomId: string | null;
}

function normalizeDomain(raw: string): string {
  return raw
    .trim()
    .toLowerCase()
    .replace(/^@+/, "")
    .replace(/\s+/g, "");
}

function extractDomain(fromAddress: string): string {
  const match = fromAddress.toLowerCase().match(/@([a-z0-9.-]+\.[a-z]{2,})/);
  return match ? normalizeDomain(match[1]) : "";
}

function findMatchingWhitelistRule(
  domain: string,
  rules: WhitelistRule[],
): WhitelistRule | null {
  if (!domain) return null;

  const exact = rules.find((r) => r.domain === domain);
  if (exact) return exact;

  // サブドメイン一致（例: mail.example.co.jp が example.co.jp に一致）
  const suffixMatches = rules
    .filter((r) => domain.endsWith(`.${r.domain}`))
    .sort((a, b) => b.domain.length - a.domain.length);
  return suffixMatches[0] ?? null;
}

function findSiteNameInSubject(subject: string, validSites: Set<string>): string | null {
  const normalizedSubject = subject.replace(/\u3000/g, " ").trim();
  if (!normalizedSubject) return null;

  // 長い現場名から優先して部分一致させる（例: テスト現場_STG を テスト現場 より優先）
  const sortedSites = Array.from(validSites).sort((a, b) => b.length - a.length);

  for (const site of sortedSites) {
    const normalizedSite = site.replace(/\u3000/g, " ").trim();
    if (normalizedSite && normalizedSubject.includes(normalizedSite)) {
      return site;
    }
  }
  return null;
}

async function sendChatworkMessage(token: string, roomId: string, body: string) {
  const res = await fetch(`https://api.chatwork.com/v2/rooms/${roomId}/messages`, {
    method: "POST",
    headers: {
      "X-ChatWorkToken": token,
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: new URLSearchParams({ body }),
  });
  if (!res.ok) {
    throw new Error(`Chatwork error (${res.status}): ${await res.text()}`);
  }
}

Deno.serve(async () => {
  const client = new ImapFlow({
    host: Deno.env.get("MAIL_HOST") ?? "",
    port: 993,
    secure: true,
    auth: {
      user: Deno.env.get("MAIL_USER") ?? "",
      pass: Deno.env.get("MAIL_PASS") ?? "",
    },
    logger: false,
    socketTimeout: 15000,
    greetingTimeout: 10000,
  });

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    );
    const chatworkToken = Deno.env.get("CHATWORK_API_TOKEN") ?? "";
    const fallbackRoomId = (Deno.env.get("CHATWORK_ROOM_ID") ?? DEFAULT_CHATWORK_ROOM_ID).trim() ||
      DEFAULT_CHATWORK_ROOM_ID;

    // 1. 現場マスタ読み込み
    const { data: sitesData, error: sitesError } = await supabase.from("sites").select("*");
    if (sitesError) throw new Error(`sites error: ${sitesError.message}`);

    const validSites = new Set<string>();
    for (const row of sitesData ?? []) {
      for (const key of ["name", "site_name", "title"]) {
        const v = row[key];
        if (typeof v === "string" && v.trim()) validSites.add(v.trim());
      }
    }

    // 2. ホワイトリスト読み込み
    const { data: whitelistData, error: wlError } = await supabase
      .from("mail_whitelist_domains")
      .select("domain, chatwork_room_id, is_active")
      .eq("is_active", true);
    if (wlError) throw new Error(`mail_whitelist_domains error: ${wlError.message}`);

    const whitelistRules: WhitelistRule[] = (whitelistData ?? [])
      .map((row) => ({
        domain: normalizeDomain(String(row.domain ?? "")),
        chatworkRoomId: row.chatwork_room_id ? String(row.chatwork_room_id).trim() : null,
      }))
      .filter((r) => r.domain.length > 0);

    await client.connect();
    const lock = await client.getMailboxLock("INBOX");
    const results: Array<{
      subject: string;
      from: string;
      domain: string;
      siteName: string | null;
      status: string;
    }> = [];

    try {
      // 未読UIDを昇順で取得し、1回あたりの上限数だけ処理する
      const uids = (await client.search({ seen: false }, { uid: true })) ?? [];
      const sortedUids = [...uids].sort((a, b) => a - b);
      const targetUids = sortedUids.slice(0, MAX_MESSAGES_PER_RUN);

      for (const uid of targetUids) {
        const msg = await client.fetchOne(String(uid), { source: true, uid: true }, { uid: true });
        if (!msg || !msg.source) continue;

        const parsed = await simpleParser(msg.source);
        const subject = parsed.subject ?? "";
        const fromAddress = parsed.from?.value?.[0]?.address ?? "";
        const domain = extractDomain(fromAddress);
        const matchedRule = findMatchingWhitelistRule(domain, whitelistRules);

        // ホワイトリスト外はスキップ（既読にはせず残す）
        if (!matchedRule) {
          results.push({
            subject,
            from: fromAddress,
            domain,
            siteName: null,
            status: "skipped_domain",
          });
          await client.messageFlagsAdd(String(uid), ["\\Seen"], { uid: true });
          continue;
        }

        const notifyRoomId = matchedRule.chatworkRoomId || fallbackRoomId;
        const siteName = findSiteNameInSubject(subject, validSites);

        // ホワイトリスト内だが現場名が判別できない場合は Chatwork へ通知
        if (!siteName) {
          if (chatworkToken) {
            const warnBody = [
              "[info][title]現場名が判別できないメールが届きました[/title]",
              `送信元: ${fromAddress || "不明"}`,
              `件名: ${subject || "(件名なし)"}`,
              "[/info]",
            ].join("\n");
            await sendChatworkMessage(chatworkToken, notifyRoomId, warnBody);
         }
         // 警告済みのメールを既読化して次回以降の重複通知を防ぐ
         await client.messageFlagsAdd(String(uid), ["\\Seen"], { uid: true });
         results.push({
           subject,
           from: fromAddress,
           domain,
           siteName: null,
           status: "skipped_unmatched_site_notified",
         });
         continue;
       }

        const uploadedUrls: string[] = [];
        const uploadedNames: string[] = [];

        for (let i = 0; i < (parsed.attachments?.length ?? 0); i++) {
          const att = parsed.attachments[i];
          const originalName = att.filename || `attachment_${i + 1}`;
          const ext = originalName.includes(".") ? `.${originalName.split(".").pop()}` : "";
          const path = `messages/${Date.now()}_${i}_mail${ext}`;

          const { error: upErr } = await supabase.storage
            .from(BUCKET_NAME)
            .upload(path, att.content, {
              contentType: att.contentType || "application/octet-stream",
              upsert: false,
            });
          if (upErr) throw new Error(`upload error: ${upErr.message}`);

          const { data: pub } = supabase.storage.from(BUCKET_NAME).getPublicUrl(path);
          uploadedUrls.push(pub.publicUrl);
          uploadedNames.push(originalName);
        }

        const bodyText = (parsed.text ?? "").trim() || subject;
        const messageId = (parsed.messageId ?? String(uid)).slice(0, 255);

        // 同一 Message-ID がすでにある場合は重複登録をスキップ
        const { data: existing } = await supabase
          .from("messages")
          .select("id")
          .eq("source_type", "email")
          .eq("source_id", messageId)
          .maybeSingle();

        if (!existing) {
          const { error: insErr } = await supabase.from("messages").insert({
            site_name: siteName,
            date: new Date().toISOString().slice(0, 10),
            content: bodyText,
            admin_name: "eagleBASE",
            source_type: "email",
            source_id: messageId,
            attachment_url: uploadedUrls.length ? uploadedUrls.join("\n") : null,
            attachment_name: uploadedNames.length ? uploadedNames.join("\n") : null,
          });
          if (insErr) throw new Error(`insert error: ${insErr.message}`);
        }

        // Xserver IMAP 側で既読化
        await client.messageFlagsAdd(String(uid), ["\\Seen"], { uid: true });

        if (chatworkToken) {
          const cwBody = [
            "[info][title]メールからメッセージ登録（eagleBASE）[/title]",
            `現場名: ${siteName}`,
            `送信元: ${fromAddress || "不明"}`,
            `件名: ${subject}`,
            `添付: ${uploadedNames.length ? uploadedNames.join(", ") : "なし"}`,
            `本文:\n${bodyText}`,
            "[/info]",
          ].join("\n");
          await sendChatworkMessage(chatworkToken, notifyRoomId, cwBody);
        }

        results.push({
          subject,
          from: fromAddress,
          domain,
          siteName,
          status: "inserted_and_notified",
        });
      }
    } finally {
      lock.release();
    }

    await client.logout();
    return new Response(JSON.stringify({ ok: true, count: results.length, results }), {
      headers: { "Content-Type": "application/json; charset=utf-8" },
    });
  } catch (err) {
    try { await client.logout(); } catch (_) {}
    return new Response(
      JSON.stringify({ ok: false, error: err instanceof Error ? err.message : String(err) }),
      { status: 500, headers: { "Content-Type": "application/json; charset=utf-8" } },
    );
  }
});
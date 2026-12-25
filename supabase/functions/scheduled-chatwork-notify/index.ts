import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const CHATWORK_API_TOKEN = Deno.env.get("CHATWORK_API_TOKEN") ?? "";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

function getJstNow(): { dateStr: string; timeStr: string; slotKey: string } {
  const now = new Date();
  const jst = new Date(now.getTime() + 9 * 60 * 60 * 1000);
  const yyyy = jst.getUTCFullYear().toString().padStart(4, "0");
  const mm = (jst.getUTCMonth() + 1).toString().padStart(2, "0");
  const dd = jst.getUTCDate().toString().padStart(2, "0");
  const hh = jst.getUTCHours().toString().padStart(2, "0");
  const min = jst.getUTCMinutes().toString().padStart(2, "0");
  const dateStr = `${yyyy}-${mm}-${dd}`;
  const timeStr = `${hh}:${min}`;
  return { dateStr, timeStr, slotKey: `${dateStr} ${timeStr}` };
}

function normalizeTime(raw: unknown): string | null {
  if (raw == null) return null;
  const s = String(raw).trim();
  if (!s) return null;
  const match = s.match(/^(\d{1,2}):(\d{2})/);
  if (!match) return null;
  return `${match[1].padStart(2, "0")}:${match[2]}`;
}

async function sendChatworkMessage(roomId: string, body: string): Promise<void> {
  if (!CHATWORK_API_TOKEN) {
    throw new Error("CHATWORK_API_TOKEN が設定されていません");
  }
  const url = `https://api.chatwork.com/v2/rooms/${encodeURIComponent(roomId)}/messages`;
  const params = new URLSearchParams();
  params.set("body", body);

  const res = await fetch(url, {
    method: "POST",
    headers: {
      "X-ChatWorkToken": CHATWORK_API_TOKEN,
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: params.toString(),
  });

  if (!res.ok) {
    const errText = await res.text();
    throw new Error(`Chatwork API エラー (${res.status}): ${errText}`);
  }
}

Deno.serve(async (req) => {
  try {
    const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);
    let forceRun = false;
    try {
      const body = await req.json();
      forceRun = body?.force === true;
    } catch {
      // リクエストボディが空の場合は通常実行
    }

    const { timeStr, slotKey } = getJstNow();

    const { data: settings, error: settingsError } = await supabase
      .from("notification_settings")
      .select("*")
      .eq("id", 1)
      .maybeSingle();

    if (settingsError) {
      throw new Error(`notification_settings 取得失敗: ${settingsError.message}`);
    }
    if (!settings) {
      return new Response(JSON.stringify({ ok: false, reason: "notification_settings not found" }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }

    const notifyTimes = [
      normalizeTime(settings.notify_time_1),
      normalizeTime(settings.notify_time_2),
      normalizeTime(settings.notify_time_3),
      normalizeTime(settings.notify_time_4),
      normalizeTime(settings.notify_time_5),
    ].filter((t): t is string => t !== null);

    if (!forceRun && !notifyTimes.includes(timeStr)) {
      return new Response(
        JSON.stringify({ ok: true, skipped: true, jstTime: timeStr, configuredTimes: notifyTimes }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    }

    if (!forceRun && settings.last_notified_slot === slotKey) {
      return new Response(
        JSON.stringify({ ok: true, skipped: true, reason: "already notified in this slot", slotKey }),
        { status: 200, headers: { "Content-Type": "application/json" } },
      );
    }

    const roomId = String(settings.chatwork_room_id ?? "").trim();
    if (!roomId) {
      return new Response(JSON.stringify({ ok: false, reason: "chatwork_room_id is empty" }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }

    // メンション対象者の取得
    let mentionPrefix = "";
    if (settings.mention_manager_id != null) {
      const { data: mgr } = await supabase
        .from("messaging_managers")
        .select("manager_name, chatwork_id")
        .eq("id", settings.mention_manager_id)
        .maybeSingle();

      if (mgr?.chatwork_id) {
        const name = String(mgr.manager_name ?? "").trim();
        mentionPrefix = `[To:${String(mgr.chatwork_id).trim()}]${name ? `${name}さん` : ""}\n`;
      }
    }

    // 対象ステータス・期間の集計
    const targetStatuses = [
      settings.target_status_1,
      settings.target_status_2,
      settings.target_status_3,
    ]
      .map((s) => (s == null ? "" : String(s).trim()))
      .filter((s) => s.length > 0);

    const periodFrom = settings.period_from ? String(settings.period_from).trim() : "";
    const periodTo = settings.period_to ? String(settings.period_to).trim() : "";

    const countTable = async (tableName: string, dateColumn: string): Promise<number> => {
      let query = supabase.from(tableName).select("id", { count: "exact", head: true });
      if (targetStatuses.length > 0) {
        query = query.in("status", targetStatuses);
      }
      if (periodFrom) {
        query = query.gte(dateColumn, periodFrom);
      }
      if (periodTo) {
        query = query.lte(dateColumn, periodTo);
      }
      const { count, error } = await query;
      if (error) {
        console.warn(`${tableName} count error:`, error.message);
        return 0;
      }
      return count ?? 0;
    };

    const [ordersCount, returnsCount, repairsCount] = await Promise.all([
      countTable("orders", "date"),
      countTable("returns", "contact_date"),
      countTable("repairs", "contact_date"),
    ]);

    const statusLabel = targetStatuses.length > 0 ? targetStatuses.join(", ") : "全ステータス";
    const periodLabel =
      periodFrom || periodTo ? `${periodFrom || "指定なし"} 〜 ${periodTo || "指定なし"}` : "全期間";

    const messageBody =
      `${mentionPrefix}[info][title]定時通知（${slotKey}）[/title]` +
      `対象状態: ${statusLabel}\n` +
      `対象期間: ${periodLabel}\n` +
      `・発注: ${ordersCount}件\n` +
      `・返却: ${returnsCount}件\n` +
      `・故障/交換: ${repairsCount}件[/info]`;

    await sendChatworkMessage(roomId, messageBody);

    // 二重送信防止用のスロット記録（カラムが存在する場合のみ反映）
    try {
      await supabase
        .from("notification_settings")
        .update({ last_notified_slot: slotKey })
        .eq("id", 1);
    } catch {
      // カラム未追加でも送信処理自体は成功扱いとする
    }

    return new Response(
      JSON.stringify({
        ok: true,
        sentAtJst: slotKey,
        roomId,
        counts: { orders: ordersCount, returns: returnsCount, repairs: repairsCount },
      }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    return new Response(JSON.stringify({ ok: false, error: msg }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }
});
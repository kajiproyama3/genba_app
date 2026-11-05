import { serve } from "https://deno.land/std@0.168.0/http/server.ts"

const LINE_CHANNEL_ACCESS_TOKEN = Deno.env.get('LINE_CHANNEL_ACCESS_TOKEN') ?? ''

// CORS ヘッダー定義
const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
}

serve(async (req) => {
  // ブラウザからの OPTIONS（プリフライト）リクエストへの応答
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    const body = await req.json()

    // 1. LINEからのWebhook受信処理（検証リクエスト・ユーザーメッセージ受信）
    if (body.events !== undefined) {
      if (body.events.length > 0) {
        for (const event of body.events) {
          if (event.type === 'message') {
            const userId = event.source.userId
            console.log(`受信したユーザーのLINE ID: ${userId}`)
          }
        }
      }
      return new Response(JSON.stringify({ message: "Webhook processed" }), {
        headers: { ...corsHeaders, "Content-Type": "application/json" },
        status: 200,
      })
    }

    // 2. アプリからのメッセージ送信リクエスト処理
    const { to_line_user_id, message_text } = body

    if (to_line_user_id && message_text) {
      const res = await fetch('https://api.line.me/v2/bot/message/push', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${LINE_CHANNEL_ACCESS_TOKEN}`,
        },
        body: JSON.stringify({
          to: to_line_user_id,
          messages: [
            {
              type: 'text',
              text: message_text,
            },
          ],
        }),
      })

      const resData = await res.json()
      return new Response(JSON.stringify(resData), {
        headers: { ...corsHeaders, "Content-Type": "application/json" },
        status: res.status,
      })
    }

    return new Response(JSON.stringify({ message: "Success" }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
      status: 200,
    })

  } catch (error) {
    return new Response(JSON.stringify({ error: error.message }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
      status: 500,
    })
  }
})
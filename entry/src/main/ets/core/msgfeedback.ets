/**
 * msgfeedback.ets —— 助手消息点赞 / 点踩后端持久化契约（纯逻辑，可脱机单测）。
 *
 * 对齐后端 `channel/web/web_feedback.go`（`GET /api/feedback` + `POST /api/feedback`），
 * 落库 SQLite `message_feedback` 表，与 Web 端跨端同步并供后续 DPO / RL 使用。
 */

export class FeedbackSubmitReq {
  channel: string;
  chat_id: string;
  turn_id: number;
  message_id: string;
  rating: number;
  prompt_text: string;
  reply_text: string;

  constructor(
    channel: string,
    chatId: string,
    turnId: number,
    messageId: string,
    rating: number,
    promptText: string,
    replyText: string,
  ) {
    this.channel = channel;
    this.chat_id = chatId;
    this.turn_id = turnId;
    this.message_id = messageId;
    this.rating = rating;
    this.prompt_text = promptText;
    this.reply_text = replyText;
  }
}

export interface FeedbackRatingsResp {
  ratings?: Record<string, number>;
}

export interface FeedbackSaveResp {
  ok?: boolean;
  rating?: number;
}

/** 再次点击已选中的 👍/👎 取消评分（返回 0），否则切换到目标评分（1 或 -1）。 */
export function toggleFeedbackRating(current: number, target: number): number {
  if (target !== 1 && target !== -1) {
    return 0;
  }
  return current === target ? 0 : target;
}

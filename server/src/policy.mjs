export const actionSchema = {
  type: "object",
  properties: {
    intent: { type: "string", enum: ["save", "query", "update", "delete", "summarize", "clarify", "unknown"] },
    confidence: { type: "number" },
    targetMemoryID: { type: ["string", "null"] },
    targetSubject: { type: ["string", "null"] },
    proposedText: { type: ["string", "null"] },
    reply: { type: "string" },
    requiresConfirmation: { type: "boolean" }
  },
  required: ["intent", "confidence", "targetMemoryID", "targetSubject", "proposedText", "reply", "requiresConfirmation"],
  additionalProperties: false
};

const sensitive = /密码|口令|密钥|验证码|取件码|取货码|电话|手机号|邮箱|电子邮件|身份证|银行卡|卡号|账号|帐号|门禁|社保卡|医保卡|护照号|信用卡|支付码|@|\d{5,}|passw(?:or)?d|apikey|secret|token/i;
const privateText = value => sensitive.test(value.normalize('NFKC').replace(/[\s\p{P}]/gu, c => c === '@' ? c : ''));
export function cleanCandidates(candidates) {
  if (!Array.isArray(candidates)) return [];
  return candidates.filter(item => item && typeof item.id === "string" && typeof item.text === "string" &&
    typeof item.timestamp === "string" && item.text.length <= 1000 && !privateText(item.text) && item.timestamp.length <= 50 && item.id.length <= 64)
    .slice(0, 8).map(item => ({ id: item.id, text: item.text, timestamp: item.timestamp }));
}

export function normalizeAction(value) {
  const allowed = new Set(actionSchema.properties.intent.enum);
  const action = value && typeof value === "object" ? value : {};
  const intent = allowed.has(action.intent) ? action.intent : "unknown";
  const confidence = Number.isFinite(Number(action.confidence)) ? Math.max(0, Math.min(1, Number(action.confidence))) : 0;
  const reply = typeof action.reply === "string" ? action.reply.slice(0, 2000) : "我还不能确定这件事，请换一种说法。";
  const proposedText = typeof action.proposedText === "string" ? action.proposedText.slice(0, 2000) : null;
  const destructive = intent === "update" || intent === "delete";
  return {
    intent,
    confidence,
    targetMemoryID: typeof action.targetMemoryID === "string" ? action.targetMemoryID : null,
    targetSubject: typeof action.targetSubject === "string" ? action.targetSubject.slice(0, 100) : null,
    proposedText,
    reply,
    requiresConfirmation: destructive || intent === "save" || Boolean(action.requiresConfirmation)
  };
}

export function requestPayload(body) {
  if (!body || typeof body !== "object" || typeof body.message !== "string" || !body.message.trim()) {
    throw new Error("message is required");
  }
  const message = body.message.trim();
  if (message.length > 1000 || privateText(message)) throw new Error('invalid message');
  return { message, candidateMemories: cleanCandidates(body.candidateMemories) };
}

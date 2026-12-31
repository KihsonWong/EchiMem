import assert from "node:assert/strict";
import { cleanCandidates, normalizeAction, requestPayload } from "../src/policy.mjs";

const safe = { id: "1", text: "护照在书房", timestamp: "12月31日 12:00" };
const privateNote = { id: "2", text: "银行卡密码是123456", timestamp: "12月31日 12:01" };
assert.deepEqual(cleanCandidates([safe, privateNote]), [safe]);
assert.equal(requestPayload({ message: "  问一下  ", candidateMemories: [safe] }).message, "问一下");
assert.throws(() => requestPayload({ message: "" }));
const update = normalizeAction({ intent: "update", confidence: 2, targetMemoryID: "1", proposedText: "护照在保险柜", reply: "请确认", requiresConfirmation: false });
assert.deepEqual(update, { intent: "update", confidence: 1, targetMemoryID: "1", targetSubject: null, proposedText: "护照在保险柜", reply: "请确认", requiresConfirmation: true });
const unknown = normalizeAction({ intent: "evil", confidence: -2, reply: 4 });
assert.equal(unknown.intent, "unknown");
assert.equal(unknown.confidence, 0);
console.log("Gateway policy tests passed");

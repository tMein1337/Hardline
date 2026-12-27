// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

// Checks that web/e2ee.worker.dart.js derives media keys the way Element Call
// and the desktop builds do. With another derivation everything looks right,
// the call connects and the keys arrive, but nobody hears anybody.
//
// Run after tool/web/build_e2ee_worker.sh: node tool/web/check_e2ee_worker.mjs

import { readFileSync } from "node:fs";
import vm from "node:vm";

const file = new URL("../../web/e2ee.worker.dart.js", import.meta.url);

// The worker as the browser runs it, with this script in place of the page.
const waiting = new Map();
const self = {
  crypto: globalThis.crypto,
  postMessage: (message) => waiting.get(message.msgId)?.(message),
};
self.self = self;
const context = vm.createContext(
  Object.assign(self, {
    console, setTimeout, clearTimeout, queueMicrotask, btoa, atob,
    // The worker recognises these by their constructors.
    Uint8Array, ArrayBuffer, Object, Array, Promise,
  }),
);
vm.runInContext(readFileSync(file, "utf8"), context);

let next = 0;
function ask(message) {
  const msgId = `check-${++next}`;
  return new Promise((resolve, reject) => {
    setTimeout(() => reject(new Error(`no answer to ${message.msgType}`)), 5000).unref();
    waiting.set(msgId, resolve);
    self.onmessage({ data: { ...message, msgId } });
  });
}

const base64 = (bytes) => Buffer.from(bytes).toString("base64");
const key = Uint8Array.from({ length: 32 }, (_, i) => i);

// "hello", encrypted by other means (Python's `cryptography`) with the
// parameters of LiveKit's web SDK, which Element Call uses: HKDF-SHA256, salt
// "LKFrameEncryptionKey", 128 zero bytes of info, AES-128-GCM, zero IV.
const hello = Uint8Array.of(
  108, 17, 68, 204, 238, 222, 129, 158, 16, 124, 188,
  25, 211, 44, 199, 247, 142, 44, 159, 122, 229,
);

await ask({
  msgType: "keyProviderInit",
  keyProviderId: "keys",
  keyOptions: {
    sharedKey: false,
    ratchetSalt: base64(Buffer.from("LKFrameEncryptionKey")),
    ratchetWindowSize: 0,
    failureTolerance: -1,
    keyRingSize: 255,
    // KeyDerivationAlgorithm.kHKDF, as createMatrixRtcKeyProvider sends it.
    keyDerivationAlgorithm: 1,
  },
});
await ask({
  msgType: "setKey",
  keyProviderId: "keys",
  participantId: "alice",
  keyIndex: 0,
  key: base64(key),
});
const answer = await ask({
  msgType: "dataCryptorDecrypt",
  keyProviderId: "keys",
  participantId: "alice",
  dataCryptorId: "check",
  algorithm: "kAesGcm",
  keyIndex: 0,
  iv: new Uint8Array(12),
  data: hello,
});

const text = answer.data && Buffer.from(answer.data).toString();
if (text !== "hello") {
  console.error("The call encryption worker derives other keys than Element Call.");
  console.error(answer.error ?? "");
  process.exit(1);
}
console.log("The call encryption worker derives the keys Element Call does.");
process.exit(0);

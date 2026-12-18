import { assertEquals, assertRejects, assertThrows } from "jsr:@std/assert@1.0.13";
import { makeTestChain, transactionPayload, unsignedJws } from "../_shared/test_chain.ts";
import { makeVerifier } from "../_shared/apple.ts";
import { checkTransaction, InvalidTransaction, verifyTransaction } from "./logic.ts";

const BUNDLE = "com.analogarchive.analogArchive";
const PRODUCT = "com.analogarchive.analogArchive.pro";

async function depsFor(root: Uint8Array, acceptXcode = false) {
  return {
    acceptXcode,
    verifierFor: (env: "Production" | "Sandbox" | "Xcode") =>
      makeVerifier(env, { roots: [root], bundleId: BUNDLE, appAppleId: 1234567890 }),
  };
}

Deno.test("a transaction signed by the chain verifies and decodes", async () => {
  const chain = await makeTestChain();
  const jws = await chain.sign(transactionPayload({ originalTransactionId: "2000000000000042" }));
  const t = await verifyTransaction(jws, await depsFor(chain.root));
  assertEquals(t.originalTransactionId, "2000000000000042");
  assertEquals(t.environment, "Sandbox");
  assertEquals(t.appAccountToken, "6f1d2c3b-0a9e-4d8c-b7a6-5f4e3d2c1b0a");
  assertEquals(t.revoked, false);
});

Deno.test("a Production transaction verifies with the app's Apple id", async () => {
  const chain = await makeTestChain();
  const jws = await chain.sign(transactionPayload({ environment: "Production" }));
  const t = await verifyTransaction(jws, await depsFor(chain.root));
  assertEquals(t.environment, "Production");
});

Deno.test("a tampered payload is refused", async () => {
  const chain = await makeTestChain();
  const jws = await chain.sign(transactionPayload());
  const [h, , s] = jws.split(".");
  const forged = btoa(JSON.stringify(transactionPayload({ originalTransactionId: "999" })))
    .replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
  await assertRejects(async () => verifyTransaction(`${h}.${forged}.${s}`, await depsFor(chain.root)), InvalidTransaction);
});

Deno.test("a chain from another root is refused", async () => {
  const theirs = await makeTestChain("Other");
  const ours = await makeTestChain();
  const jws = await theirs.sign(transactionPayload());
  await assertRejects(async () => verifyTransaction(jws, await depsFor(ours.root)), InvalidTransaction);
});

Deno.test("another app's transaction is refused", async () => {
  const chain = await makeTestChain();
  const jws = await chain.sign(transactionPayload({ bundleId: "com.example.other" }));
  await assertRejects(async () => verifyTransaction(jws, await depsFor(chain.root)), InvalidTransaction);
});

Deno.test("Xcode transactions only where accepted", async () => {
  const chain = await makeTestChain();
  const jws = unsignedJws(transactionPayload({ environment: "Xcode", originalTransactionId: "0" }));
  await assertRejects(async () => verifyTransaction(jws, await depsFor(chain.root, false)), InvalidTransaction);
  const t = await verifyTransaction(jws, await depsFor(chain.root, true));
  assertEquals(t.environment, "Xcode");
});

Deno.test("an unknown environment is refused", async () => {
  const chain = await makeTestChain();
  const jws = await chain.sign(transactionPayload({ environment: "LocalTesting" }));
  await assertRejects(async () => verifyTransaction(jws, await depsFor(chain.root, true)), InvalidTransaction);
});

Deno.test("garbage is refused", async () => {
  const chain = await makeTestChain();
  await assertRejects(async () => verifyTransaction("not.a.jws", await depsFor(chain.root)), InvalidTransaction);
  await assertRejects(async () => verifyTransaction("", await depsFor(chain.root)), InvalidTransaction);
});

Deno.test("revocation and a missing token are read", async () => {
  const chain = await makeTestChain();
  const jws = await chain.sign(transactionPayload({ revocationDate: Date.now(), revocationReason: 0, appAccountToken: undefined }));
  const t = await verifyTransaction(jws, await depsFor(chain.root));
  assertEquals(t.revoked, true);
  assertEquals(t.appAccountToken, null);
});

Deno.test("checkTransaction wants our bundle, our product, non-consumable", () => {
  const ok = { originalTransactionId: "1", productId: PRODUCT, bundleId: BUNDLE, environment: "Sandbox" as const,
    appAccountToken: null, revoked: false, type: "Non-Consumable" };
  checkTransaction(ok, { bundleId: BUNDLE, productId: PRODUCT });
  assertThrows(() => checkTransaction({ ...ok, bundleId: "x" }, { bundleId: BUNDLE, productId: PRODUCT }), InvalidTransaction);
  assertThrows(() => checkTransaction({ ...ok, productId: "x" }, { bundleId: BUNDLE, productId: PRODUCT }), InvalidTransaction);
  assertThrows(() => checkTransaction({ ...ok, type: "Consumable" }, { bundleId: BUNDLE, productId: PRODUCT }), InvalidTransaction);
});

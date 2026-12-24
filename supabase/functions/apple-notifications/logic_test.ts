import { assertEquals, assertRejects } from "jsr:@std/assert@1.0.13";
import { makeTestChain, transactionPayload } from "../_shared/test_chain.ts";
import { makeVerifier } from "../_shared/apple.ts";
import { type NotificationDb, handleNotification } from "./logic.ts";

const BUNDLE = "com.analogarchive.analogArchive";
const PRODUCT = "com.analogarchive.analogArchive.pro";
const APP_ID = 1234567890;

function fakeDb({ revokeFailsOnce = false } = {}) {
  const seen = new Set<string>();
  const revoked = new Set<string>();
  let fail = revokeFailsOnce;
  const calls = { log: 0, revoke: [] as [string, string][] };
  const db: NotificationDb = {
    async log(uuid) {
      calls.log++;
      if (seen.has(uuid)) return false;
      seen.add(uuid);
      return true;
    },
    async revoke(otid, reason) {
      if (fail) {
        fail = false;
        throw new Error("connection lost");
      }
      calls.revoke.push([otid, reason]);
      if (revoked.has(otid)) return 0;
      revoked.add(otid);
      return 1;
    },
  };
  return { db, calls, revoked };
}

async function notification(chain: Awaited<ReturnType<typeof makeTestChain>>, type: string, over: Record<string, unknown> = {}) {
  const tx = await chain.sign(transactionPayload({ originalTransactionId: "2000000000000777" }));
  return chain.sign({
    notificationType: type,
    notificationUUID: "1b2c3d4e-0000-4000-8000-000000000001",
    version: "2.0",
    signedDate: Date.now(),
    data: { appAppleId: APP_ID, bundleId: BUNDLE, environment: "Sandbox", signedTransactionInfo: tx },
    ...over,
  });
}

function deps(root: Uint8Array, db: NotificationDb) {
  return {
    productId: PRODUCT,
    db,
    verifierFor: (env: "Production" | "Sandbox" | "Xcode") =>
      makeVerifier(env, { roots: [root], bundleId: BUNDLE, appAppleId: APP_ID }),
  };
}

Deno.test("a refund revokes the purchase once", async () => {
  const chain = await makeTestChain();
  const { db, calls } = fakeDb();
  const r = await handleNotification(await notification(chain, "REFUND"), deps(chain.root, db));
  assertEquals(r, { status: 200, action: "revoked" });
  assertEquals(calls.revoke, [["2000000000000777", "REFUND"]]);
});

Deno.test("a revoke (Family Sharing loss) also revokes", async () => {
  const chain = await makeTestChain();
  const { db, calls } = fakeDb();
  const r = await handleNotification(await notification(chain, "REVOKE"), deps(chain.root, db));
  assertEquals(r.action, "revoked");
  assertEquals(calls.revoke.length, 1);
});

Deno.test("Apple's retry of the same notification changes nothing", async () => {
  const chain = await makeTestChain();
  const { db, revoked } = fakeDb();
  const n = await notification(chain, "REFUND");
  await handleNotification(n, deps(chain.root, db));
  const again = await handleNotification(n, deps(chain.root, db));
  assertEquals(again, { status: 200, action: "duplicate" });
  assertEquals([...revoked], ["2000000000000777"]);
});

Deno.test("a refund whose revoke failed is applied on Apple's retry", async () => {
  const chain = await makeTestChain();
  const { db, revoked } = fakeDb({ revokeFailsOnce: true });
  const n = await notification(chain, "REFUND");
  await assertRejects(() => handleNotification(n, deps(chain.root, db)));
  assertEquals(revoked.size, 0);
  const again = await handleNotification(n, deps(chain.root, db));
  assertEquals(again, { status: 200, action: "revoked" });
  assertEquals([...revoked], ["2000000000000777"]);
});

Deno.test("other types are only logged", async () => {
  const chain = await makeTestChain();
  const { db, calls } = fakeDb();
  const r = await handleNotification(await notification(chain, "CONSUMPTION_REQUEST"), deps(chain.root, db));
  assertEquals(r, { status: 200, action: "logged" });
  assertEquals(calls.revoke.length, 0);
  assertEquals(calls.log, 1);
});

Deno.test("a TEST notification without a transaction is logged", async () => {
  const chain = await makeTestChain();
  const { db } = fakeDb();
  const n = await chain.sign({
    notificationType: "TEST", notificationUUID: "1b2c3d4e-0000-4000-8000-000000000002", version: "2.0",
    signedDate: Date.now(), data: { appAppleId: APP_ID, bundleId: BUNDLE, environment: "Sandbox" },
  });
  assertEquals((await handleNotification(n, deps(chain.root, db))).action, "logged");
});

Deno.test("a bad signature is refused and touches nothing", async () => {
  const theirs = await makeTestChain("Other");
  const ours = await makeTestChain();
  const { db, calls } = fakeDb();
  const r = await handleNotification(await notification(theirs, "REFUND"), deps(ours.root, db));
  assertEquals(r, { status: 400, action: "invalid" });
  assertEquals(calls.log, 0);
  assertEquals(calls.revoke.length, 0);
});

Deno.test("another app's notification is refused", async () => {
  const chain = await makeTestChain();
  const { db, calls } = fakeDb();
  const tx = await chain.sign(transactionPayload({ bundleId: "com.example.other" }));
  const n = await chain.sign({
    notificationType: "REFUND", notificationUUID: "1b2c3d4e-0000-4000-8000-000000000003", version: "2.0",
    signedDate: Date.now(), data: { appAppleId: APP_ID, bundleId: "com.example.other", environment: "Sandbox", signedTransactionInfo: tx },
  });
  assertEquals((await handleNotification(n, deps(chain.root, db))).action, "invalid");
  assertEquals(calls.revoke.length, 0);
});

Deno.test("a refund of another product is logged, not revoked", async () => {
  const chain = await makeTestChain();
  const { db, calls } = fakeDb();
  const tx = await chain.sign(transactionPayload({ productId: "com.analogarchive.analogArchive.other" }));
  const n = await chain.sign({
    notificationType: "REFUND", notificationUUID: "1b2c3d4e-0000-4000-8000-000000000004", version: "2.0",
    signedDate: Date.now(), data: { appAppleId: APP_ID, bundleId: BUNDLE, environment: "Sandbox", signedTransactionInfo: tx },
  });
  assertEquals((await handleNotification(n, deps(chain.root, db))).action, "logged");
  assertEquals(calls.revoke.length, 0);
});

Deno.test("garbage is refused", async () => {
  const chain = await makeTestChain();
  const { db } = fakeDb();
  assertEquals((await handleNotification("x.y.z", deps(chain.root, db))).status, 400);
  assertEquals((await handleNotification("", deps(chain.root, db))).status, 400);
});

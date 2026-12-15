// The key never leaves IndexedDB. Same-origin code can use it, so this is for private devices.
const STORE = "profiles";

async function transaction(mode, operation) {
  const db = await new Promise((resolve, reject) => {
    const request = indexedDB.open("openuu-web-connections", 1);
    request.onupgradeneeded = () => request.result.createObjectStore(STORE);
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  try {
    return await new Promise((resolve, reject) => {
      const tx = db.transaction(STORE, mode);
      tx.onabort = () => reject(tx.error || new Error("Storage unavailable"));
      const request = operation(tx.objectStore(STORE));
      tx.oncomplete = () => resolve(request.result);
    });
  } finally {
    db.close();
  }
}

export async function readConnections(onCorrupt) {
  const rows = await transaction("readonly", (store) => store.getAll());
  const results = await Promise.allSettled(rows.map(async ({ id, key, iv, data }) => {
    const bytes = await crypto.subtle.decrypt({ name: "AES-GCM", iv }, key, data);
    const profile = JSON.parse(new TextDecoder().decode(bytes));
    if (
      !profile ||
      profile.mode !== "code" ||
      typeof profile.key !== "string" ||
      !/^code:\d{9}$/.test(profile.key) ||
      !/^\d{9}$/.test(profile.code) ||
      typeof profile.pin !== "string" ||
      profile.pin.length === 0 ||
      typeof profile.coordUrl !== "string" ||
      typeof profile.relayUrl !== "string" ||
      typeof profile.relayAuthToken !== "string" ||
      !Number.isFinite(profile.savedAt)
    ) {
      throw new Error("Invalid saved connection");
    }
    return { ...profile, id };
  }));
  if (results.some((row) => row.status === "rejected")) onCorrupt?.();
  return results.filter((row) => row.status === "fulfilled").map((row) => row.value)
    .sort((a, b) => b.savedAt - a.savedAt);
}

export async function saveConnection(profile) {
  const id = profile.id || crypto.randomUUID();
  const key = await crypto.subtle.generateKey({ name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const bytes = new TextEncoder().encode(JSON.stringify({ ...profile, savedAt: Date.now() }));
  const data = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, bytes);
  await transaction("readwrite", (store) => store.put({ id, key, iv, data }, id));
  return id;
}

export function deleteConnection(id) {
  return transaction("readwrite", (store) => id ? store.delete(id) : store.clear());
}

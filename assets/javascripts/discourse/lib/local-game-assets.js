// Only directory handles are persisted. File bytes stay in the browser.
export async function savedDirectory(key, handle) {
  const db = await new Promise((resolve, reject) => {
    const request = indexedDB.open("vsschematics-game-directory", 1);
    request.onupgradeneeded = () =>
      request.result.createObjectStore("directories");
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
  try {
    return await new Promise((resolve, reject) => {
      const tx = db.transaction(
        "directories",
        handle ? "readwrite" : "readonly"
      );
      const store = tx.objectStore("directories");
      const request = handle ? store.put(handle, key) : store.get(key);
      tx.oncomplete = () => resolve(request.result);
      tx.onabort = tx.onerror = () => reject(tx.error);
    });
  } finally {
    db.close();
  }
}

function firstMatch(names, pattern) {
  // Game assets commonly use e.g. block/wood/planks/oak*.
  const [start, end] = pattern.split("*");
  return names
    .filter((name) => name.startsWith(start) && name.endsWith(end))
    .sort()[0];
}

function assetIndex(name, version, lookup) {
  const cache = new Map();
  async function find(kind, reference) {
    if (typeof reference !== "string") {
      return null;
    }
    const [domain, path] = reference.includes(":")
      ? reference.split(":")
      : ["game", reference];
    if (
      !/^[\w-]+$/.test(domain) ||
      !path ||
      path
        .split("/")
        .some((s) => !/^[\w.*-]+$/.test(s) || s === ".." || s === ".")
    ) {
      return null;
    }
    const sources =
      domain === "game" ? ["survival", "creative", "game"] : [domain];
    const extension = kind === "textures" ? ".png" : ".json";
    for (const source of sources) {
      const key = `${source}/${kind}/${path}${extension}`;
      if (!cache.has(key)) {
        cache.set(key, lookup(key));
      }
      const file = await cache.get(key);
      if (file) {
        return file;
      }
    }
    return null;
  }
  return { name, version, find };
}

export async function assetsFromHandle(root) {
  const assets =
    root.name.toLowerCase() === "assets"
      ? root
      : await root.getDirectoryHandle("assets");
  await assets.getDirectoryHandle("game");
  const directories = new Map([["", Promise.resolve(assets)]]);
  function directory(path) {
    if (!directories.has(path)) {
      const segments = path.split("/");
      const last = segments.pop();
      directories.set(
        path,
        directory(segments.join("/")).then((parent) =>
          parent.getDirectoryHandle(last)
        )
      );
    }
    return directories.get(path);
  }
  const entries = [];
  for await (const name of assets.keys()) {
    entries.push(name);
  }
  const version = entries.find(
    (s) => s.startsWith("version-") && s.endsWith(".txt")
  );
  return assetIndex(root.name, version?.slice(8, -4), async (path) => {
    const segments = path.split("/");
    let file = segments.pop();
    try {
      const dir = await directory(segments.join("/"));
      if (file.includes("*")) {
        const names = [];
        for await (const [name, handle] of dir.entries()) {
          if (handle.kind === "file") {
            names.push(name);
          }
        }
        file = firstMatch(names, file);
      }
      return file ? await (await dir.getFileHandle(file)).getFile() : null;
    } catch (e) {
      if (e.name === "NotFoundError" || e.name === "TypeMismatchError") {
        return null;
      }
      throw e;
    }
  });
}

export function assetsFromFiles(files) {
  const index = new Map();
  const byDirectory = new Map();
  const folder = files[0]?.webkitRelativePath.split("/")[0];
  const prefix =
    folder?.toLowerCase() === "assets" ? folder + "/" : folder + "/assets/";
  let version;
  for (const file of files) {
    if (!file.webkitRelativePath.startsWith(prefix)) {
      continue;
    }
    const path = file.webkitRelativePath.slice(prefix.length);
    if (/^version-[^/]+\.txt$/.test(path)) {
      version = path.slice(8, -4);
    }
    if (/^[^/]+\/(?:textures\/.+\.png|shapes\/.+\.json)$/i.test(path)) {
      index.set(path, file);
      const directory = path.slice(0, path.lastIndexOf("/"));
      if (!byDirectory.has(directory)) {
        byDirectory.set(directory, []);
      }
      byDirectory.get(directory).push(path);
    }
  }
  if (!index.size) {
    throw new Error("Missing game assets");
  }
  return assetIndex(folder, version, (path) => {
    const directory = path.slice(0, path.lastIndexOf("/"));
    const key = path.includes("*")
      ? firstMatch(byDirectory.get(directory) || [], path)
      : path;
    return index.get(key);
  });
}

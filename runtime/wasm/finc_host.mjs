// FinCore Universal WebAssembly 3.0 + JSPI + SharedArrayBuffer SMP Host Runtime
// Zero dependencies. Works identically in Node.js (v22+/v26+) and modern Web Browsers
// (Main Thread or Web Worker), modeled on unkernel's paravirtual Wasm+JS bridge.
//
// Features:
//   - JSPI (`WebAssembly.Suspending` / `WebAssembly.promising`): synchronous FinCore
//     calls to SleepMs, Yield, Fetch, KV, StreamRead, and Join suspend the real
//     Wasm stack natively without Asyncify and without blocking the JS event loop.
//   - Shared Memory (`WebAssembly.Memory({ shared: true })` / `SharedArrayBuffer`) +
//     `0xFE` WebAssembly Threads atomics + real OS Worker Threads (`worker_threads`
//     in Node.js, `Worker` in browsers) sharing linear memory.
//   - Paravirtual host services (`finc_host`): monotonic clock, timers, HTTP `fetch`,
//     async KV store, WebSocket / custom `vsock://` / `echo://` byte streams, CSPRNG.
//
// CLI usage (Node.js):
//   node finc/runtime/wasm/finc_host.mjs path/to/program.wasm

const isNode =
  typeof process !== "undefined" &&
  typeof process.versions === "object" &&
  !!process.versions.node;

const hasJSPI =
  typeof WebAssembly.Suspending === "function" &&
  typeof WebAssembly.promising === "function";

const utf8Dec = new TextDecoder("utf-8");
const utf8Enc = new TextEncoder();

function readUleb(bytes, state) {
  let res = 0;
  let shift = 0;
  while (state.pos < bytes.length) {
    const b = bytes[state.pos++];
    res |= (b & 0x7f) << shift;
    if ((b & 0x80) === 0) break;
    shift += 7;
  }
  return res >>> 0;
}

/**
 * Inspect a compiled Wasm binary to detect whether it imports shared `env.memory`
 * and extract its exact `{ initial, maximum, shared }` page limits.
 */
export function inspectWasmMemoryImport(wasmBytes) {
  const bytes = wasmBytes instanceof Uint8Array ? wasmBytes : new Uint8Array(wasmBytes);
  const st = { pos: 8 }; // skip \0asm + version
  while (st.pos < bytes.length) {
    const secId = bytes[st.pos++];
    const secLen = readUleb(bytes, st);
    const secEnd = st.pos + secLen;
    if (secId === 2) {
      // Import section
      const count = readUleb(bytes, st);
      for (let i = 0; i < count; i++) {
        const modLen = readUleb(bytes, st);
        const mod = utf8Dec.decode(bytes.subarray(st.pos, st.pos + modLen));
        st.pos += modLen;
        const nmLen = readUleb(bytes, st);
        const nm = utf8Dec.decode(bytes.subarray(st.pos, st.pos + nmLen));
        st.pos += nmLen;
        const kind = bytes[st.pos++];
        if (kind === 0x00) {
          readUleb(bytes, st); // type idx
        } else if (kind === 0x01) {
          st.pos++; // elem type
          const flags = bytes[st.pos++];
          readUleb(bytes, st);
          if (flags & 1) readUleb(bytes, st);
        } else if (kind === 0x02) {
          const flags = bytes[st.pos++];
          const initial = readUleb(bytes, st);
          const maximum = flags & 1 ? readUleb(bytes, st) : undefined;
          const shared = (flags & 2) !== 0;
          if (mod === "env" && nm === "memory") {
            return { imported: true, initial, maximum, shared };
          }
        } else if (kind === 0x03) {
          st.pos += 2; // valtype + mutability
        }
      }
      break;
    }
    st.pos = secEnd;
  }
  return { imported: false, initial: 16, maximum: undefined, shared: false };
}

function wrapSuspending(fn) {
  return hasJSPI ? new WebAssembly.Suspending(fn) : fn;
}

function wrapPromising(fn) {
  return hasJSPI ? WebAssembly.promising(fn) : (...args) => Promise.resolve(fn(...args));
}

function createQueueStream(onWrite, onClose) {
  const chunks = [];
  const waiters = [];
  let closed = false;
  return {
    push(u8) {
      if (closed) return;
      if (waiters.length > 0) {
        waiters.shift()(u8);
      } else {
        chunks.push(u8);
      }
    },
    end() {
      if (closed) return;
      closed = true;
      while (waiters.length > 0) waiters.shift()(null);
    },
    write(u8) {
      if (closed) return -1;
      return onWrite ? onWrite(u8) : u8.length;
    },
    async read() {
      if (chunks.length > 0) return chunks.shift();
      if (closed) return null;
      return new Promise((resolve) => waiters.push(resolve));
    },
    close() {
      this.end();
      if (onClose) onClose();
    },
  };
}

const WORKER_BOOTSTRAP_JS = `
const hasJSPI = typeof WebAssembly.Suspending === 'function' && typeof WebAssembly.promising === 'function';
const wrapSusp = (fn) => hasJSPI ? new WebAssembly.Suspending(fn) : fn;
const wrapProm = (fn) => hasJSPI ? WebAssembly.promising(fn) : (...a) => Promise.resolve(fn(...a));
const utf8Dec = new TextDecoder('utf-8');

async function runWorker(msg, postOut) {
  const { wasmModule, memory, fnIdx, envPtr, arg, stackTop } = msg;
  const readBytes = (p, l) => new Uint8Array(memory.buffer, p >>> 0, l >>> 0).slice();
  const imports = {
    env: { memory },
    wasi_snapshot_preview1: {
      fd_write(fd, iovs, iovsLen, nwritten) {
        const dv = new DataView(memory.buffer);
        let total = 0;
        let out = '';
        for (let i = 0; i < iovsLen; i++) {
          const ptr = dv.getUint32(iovs + i * 8, true);
          const len = dv.getUint32(iovs + i * 8 + 4, true);
          out += utf8Dec.decode(readBytes(ptr, len));
          total += len;
        }
        dv.setUint32(nwritten, total, true);
        if (out.length && postOut) postOut({ type: 'stdout', fd, text: out });
        return 0;
      },
    },
    finc_host: {
      fc_host_now_ns() { return BigInt(Math.round(performance.now() * 1e6)); },
      fc_host_sleep_ms: wrapSusp(async (ms) => { await new Promise((r) => setTimeout(r, ms >>> 0)); }),
      fc_host_yield: wrapSusp(async () => { await new Promise((r) => setTimeout(r, 0)); }),
      fc_host_fetch: wrapSusp(async () => -1),
      fc_host_kv_get: wrapSusp(async () => -1),
      fc_host_kv_set: wrapSusp(async () => 0),
      fc_host_kv_del: wrapSusp(async () => 0),
      fc_host_stream_open: wrapSusp(async () => -1),
      fc_host_stream_write() { return -1; },
      fc_host_stream_read: wrapSusp(async () => -1),
      fc_host_stream_close() {},
      fc_host_random(ptr, len) {
        const tmp = new Uint8Array(len >>> 0);
        crypto.getRandomValues(tmp);
        new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0).set(tmp);
        return 1;
      },
      fc_host_spawn_worker() { return -1; },
      fc_host_join_worker: wrapSusp(async () => -1),
      fc_host_cpu_count() { return 1; },
    },
  };
  const instance = await WebAssembly.instantiate(wasmModule, imports);
  const entry = wrapProm(instance.exports._fc_worker_entry);
  await entry(fnIdx | 0, envPtr | 0, arg | 0, stackTop | 0);
}

if (typeof process !== 'undefined' && process.versions && process.versions.node) {
  import('node:worker_threads').then(({ parentPort, workerData }) => {
    runWorker(workerData, (m) => parentPort.postMessage(m))
      .then(() => parentPort.postMessage({ type: 'done', code: 0 }))
      .catch((err) => parentPort.postMessage({ type: 'error', message: String(err && err.stack || err) }));
  });
} else {
  self.onmessage = (ev) => {
    runWorker(ev.data, (m) => self.postMessage(m))
      .then(() => self.postMessage({ type: 'done', code: 0 }))
      .catch((err) => self.postMessage({ type: 'error', message: String(err && err.stack || err) }));
  };
}
`;

/**
 * Create a FinCore host runtime (imports + lifecycle) for a Wasm module.
 */
export async function createFinCoreHost(wasmModule, memInfo, options = {}) {
  let memory = null;
  if (memInfo && memInfo.imported) {
    memory = new WebAssembly.Memory({
      initial: memInfo.initial,
      maximum: memInfo.maximum ?? Math.max(memInfo.initial + 256, 256),
      shared: !!memInfo.shared,
    });
  }

  let stdoutBuf = "";
  let stderrBuf = "";
  const kvStore = options.kv instanceof Map ? options.kv : new Map();
  const vfsFiles = new Map();
  const vfsDirs = new Set(["/", "."]);
  const envMap = new Map(Object.entries(options.env || { HOME: "/home/finc", XDG_CACHE_HOME: "/home/finc/.cache" }));

  const normVfsPath = (raw) => {
    let p = String(raw || "").replace(/\\/g, "/");
    const isAbs = p.startsWith("/");
    const parts = [];
    for (const seg of p.split("/")) {
      if (!seg || seg === ".") continue;
      if (seg === "..") {
        if (parts.length > 0 && parts[parts.length - 1] !== "..") parts.pop();
        else if (!isAbs) parts.push("..");
      } else {
        parts.push(seg);
      }
    }
    if (isAbs) return "/" + parts.join("/");
    return parts.length ? parts.join("/") : ".";
  };
  const vfsEnsureParents = (np) => {
    const isAbs = np.startsWith("/");
    const parts = np.split("/").filter(Boolean);
    let cur = isAbs ? "" : "";
    for (let i = 0; i < parts.length - 1; i++) {
      cur = cur ? (cur + "/" + parts[i]) : (isAbs ? "/" + parts[i] : parts[i]);
      vfsDirs.add(cur);
    }
  };
  const vfsSetFile = (rawPath, data) => {
    const np = normVfsPath(rawPath);
    const u8 = data instanceof Uint8Array ? data : utf8Enc.encode(String(data));
    vfsFiles.set(np, u8);
    vfsEnsureParents(np);
    // Also mirror relative <-> /workspace/ paths for seamless LSP file:// URI resolution
    if (!np.startsWith("/") && np !== ".") {
      const ws = "/workspace/" + np;
      vfsFiles.set(ws, u8);
      vfsEnsureParents(ws);
    } else if (np.startsWith("/workspace/")) {
      const rel = np.slice("/workspace/".length);
      vfsFiles.set(rel, u8);
      vfsEnsureParents(rel);
    }
  };
  if (options.vfs) {
    const entries = options.vfs instanceof Map ? options.vfs.entries() : Object.entries(options.vfs);
    for (const [k, v] of entries) vfsSetFile(k, v);
  }
  const stdinChunks = [];
  const stdinWaiters = [];
  let stdinClosed = false;
  let stdinCarry = null;
  const pushStdin = (data) => {
    if (stdinClosed) return;
    const u8 = data instanceof Uint8Array ? data : utf8Enc.encode(String(data));
    if (u8.length === 0) return;
    if (stdinWaiters.length > 0) stdinWaiters.shift()(u8);
    else stdinChunks.push(u8);
  };
  const closeStdin = () => {
    if (stdinClosed) return;
    stdinClosed = true;
    while (stdinWaiters.length > 0) stdinWaiters.shift()(null);
  };

  const streams = new Map();
  let nextStreamId = 1;
  const workers = new Map();
  let nextWorkerId = 1;
  let browserWorkerBlobUrl = null;
  let nodeWorkerThreads = null;
  let nodeOs = null;
  if (isNode) {
    nodeWorkerThreads = await import("node:worker_threads");
    nodeOs = await import("node:os");
  }

  const getMem = () => memory;
  // Always copy out of SharedArrayBuffer before TextDecoder / fetch / crypto!
  const readBytes = (ptr, len) => new Uint8Array(getMem().buffer, ptr >>> 0, len >>> 0).slice();
  const readStr = (ptr, len) => utf8Dec.decode(readBytes(ptr, len));
  const writeBytes = (ptr, cap, src) => {
    const n = Math.min(src.length, cap >>> 0);
    if (n > 0) new Uint8Array(getMem().buffer, ptr >>> 0, n).set(src.subarray(0, n));
    return n;
  };

  const emitOutput = (fd, text) => {
    if (fd === 2) {
      stderrBuf += text;
      if (options.onStderr) options.onStderr(text);
      else if (options.printStdout !== false && isNode) process.stderr.write(text);
    } else {
      stdoutBuf += text;
      if (options.onStdout) options.onStdout(text);
      else if (options.printStdout !== false && isNode) process.stdout.write(text);
    }
  };

  const fetchImpl = options.fetch || globalThis.fetch;

  const imports = {
    ...(memory ? { env: { memory } } : {}),
    wasi_snapshot_preview1: {
      fd_write(fd, iovs, iovsLen, nwritten) {
        const dv = new DataView(getMem().buffer);
        let total = 0;
        let out = "";
        for (let i = 0; i < iovsLen; i++) {
          const ptr = dv.getUint32(iovs + i * 8, true);
          const len = dv.getUint32(iovs + i * 8 + 4, true);
          out += readStr(ptr, len);
          total += len;
        }
        dv.setUint32(nwritten, total, true);
        if (out.length) emitOutput(fd, out);
        return 0;
      },
    },
    finc_host: {
      fc_host_now_ns() {
        return BigInt(Math.round(performance.now() * 1e6));
      },
      fc_host_sleep_ms: wrapSuspending(async (ms) => {
        await new Promise((r) => setTimeout(r, ms >>> 0));
      }),
      fc_host_yield: wrapSuspending(async () => {
        await new Promise((r) => setTimeout(r, 0));
      }),
      fc_host_fetch: wrapSuspending(async (mPtr, mLen, uPtr, uLen, reqPtr, reqLen, respPtr, respCap, outLenPtr) => {
        try {
          const method = readStr(mPtr, mLen);
          const url = readStr(uPtr, uLen);
          const init = { method };
          if ((reqLen >>> 0) > 0 && method !== "GET" && method !== "HEAD") {
            init.body = readBytes(reqPtr, reqLen);
          }
          const resp = await fetchImpl(url, init);
          const ab = await resp.arrayBuffer();
          const body = new Uint8Array(ab);
          const n = writeBytes(respPtr, respCap, body);
          if ((outLenPtr >>> 0) !== 0) {
            new DataView(getMem().buffer).setUint32(outLenPtr >>> 0, n >>> 0, true);
          }
          return resp.status | 0;
        } catch {
          return -1;
        }
      }),
      fc_host_kv_get: wrapSuspending(async (kPtr, kLen, dstPtr, dstCap) => {
        const key = readStr(kPtr, kLen);
        let val = kvStore.get(key);
        if (val === undefined && !isNode && typeof localStorage !== "undefined") {
          const s = localStorage.getItem("finc_kv:" + key);
          if (s !== null) val = utf8Enc.encode(s);
        }
        if (val === undefined) return -1;
        const u8 = val instanceof Uint8Array ? val : utf8Enc.encode(String(val));
        return writeBytes(dstPtr, dstCap, u8) | 0;
      }),
      fc_host_kv_set: wrapSuspending(async (kPtr, kLen, vPtr, vLen) => {
        const key = readStr(kPtr, kLen);
        const val = readBytes(vPtr, vLen);
        kvStore.set(key, val);
        if (!isNode && typeof localStorage !== "undefined") {
          try {
            localStorage.setItem("finc_kv:" + key, utf8Dec.decode(val));
          } catch {}
        }
        return 1;
      }),
      fc_host_kv_del: wrapSuspending(async (kPtr, kLen) => {
        const key = readStr(kPtr, kLen);
        const existed = kvStore.delete(key);
        if (!isNode && typeof localStorage !== "undefined") {
          try {
            localStorage.removeItem("finc_kv:" + key);
          } catch {}
        }
        return existed ? 1 : 0;
      }),
      fc_host_stream_open: wrapSuspending(async (tPtr, tLen) => {
        const target = readStr(tPtr, tLen);
        const id = nextStreamId++;
        if (target.startsWith("echo://")) {
          const qs = createQueueStream((u8) => {
            qs.push(u8.slice());
            return u8.length;
          });
          streams.set(id, qs);
          return id;
        }
        if (options.onStreamOpen) {
          const custom = await options.onStreamOpen(target);
          if (!custom) return -1;
          streams.set(id, custom);
          return id;
        }
        if (target.startsWith("ws://") || target.startsWith("wss://")) {
          const WS = globalThis.WebSocket;
          if (!WS) return -1;
          return new Promise((resolve) => {
            const ws = new WS(target);
            ws.binaryType = "arraybuffer";
            const qs = createQueueStream(
              (u8) => {
                if (ws.readyState !== 1) return -1;
                ws.send(u8);
                return u8.length;
              },
              () => {
                try { ws.close(); } catch {}
              }
            );
            ws.onopen = () => {
              streams.set(id, qs);
              resolve(id);
            };
            ws.onmessage = (ev) => {
              if (ev.data instanceof ArrayBuffer) qs.push(new Uint8Array(ev.data));
              else if (typeof ev.data === "string") qs.push(utf8Enc.encode(ev.data));
            };
            ws.onclose = () => qs.end();
            ws.onerror = () => {
              qs.end();
              if (!streams.has(id)) resolve(-1);
            };
          });
        }
        return -1;
      }),
      fc_host_stream_write(id, dPtr, dLen) {
        const s = streams.get(id | 0);
        if (!s) return -1;
        return s.write(readBytes(dPtr, dLen)) | 0;
      },
      fc_host_stream_read: wrapSuspending(async (id, dstPtr, dstCap) => {
        const s = streams.get(id | 0);
        if (!s) return -1;
        const chunk = await s.read();
        if (chunk === null) return 0;
        return writeBytes(dstPtr, dstCap, chunk) | 0;
      }),
      fc_host_stream_close(id) {
        const s = streams.get(id | 0);
        if (s) {
          s.close();
          streams.delete(id | 0);
        }
      },
      fc_host_random(dstPtr, dstLen) {
        const n = dstLen >>> 0;
        if (n === 0) return 1;
        const tmp = new Uint8Array(n);
        crypto.getRandomValues(tmp);
        new Uint8Array(getMem().buffer, dstPtr >>> 0, n).set(tmp);
        return 1;
      },
      fc_host_spawn_worker(fnIdx, envPtr, arg) {
        if (!memory || !(memory.buffer instanceof SharedArrayBuffer)) {
          return -1;
        }
        // Allocate a dedicated 64 KiB stack page for this worker in shared memory.
        const prevPages = memory.grow(1);
        const stackTop = ((prevPages + 1) * 65536 - 16) >>> 0;
        const id = nextWorkerId++;
        const payload = { wasmModule, memory, fnIdx: fnIdx | 0, envPtr: envPtr | 0, arg: arg | 0, stackTop };

        if (isNode && nodeWorkerThreads) {
          let resolveDone;
          const donePromise = new Promise((r) => { resolveDone = r; });
          const w = new nodeWorkerThreads.Worker(WORKER_BOOTSTRAP_JS, { eval: true, workerData: payload });
          let settled = false;
          const finish = (code) => {
            if (!settled) {
              settled = true;
              resolveDone(code);
            }
          };
          w.on("message", (m) => {
            if (m.type === "stdout") emitOutput(m.fd, m.text);
            else if (m.type === "done") finish(m.code | 0);
            else if (m.type === "error") {
              emitOutput(2, "[worker error] " + m.message + "\n");
              finish(-1);
            }
          });
          w.on("error", (err) => {
            emitOutput(2, "[worker error] " + String(err) + "\n");
            finish(-1);
          });
          w.on("exit", (code) => finish(code === 0 ? 0 : -1));
          workers.set(id, { worker: w, donePromise });
          return id;
        }

        if (typeof Worker === "function") {
          if (!browserWorkerBlobUrl) {
            browserWorkerBlobUrl = URL.createObjectURL(
              new Blob([WORKER_BOOTSTRAP_JS], { type: "application/javascript" })
            );
          }
          let resolveDone;
          const donePromise = new Promise((r) => { resolveDone = r; });
          const w = new Worker(browserWorkerBlobUrl, { type: "module" });
          w.onmessage = (ev) => {
            const m = ev.data;
            if (m.type === "stdout") emitOutput(m.fd, m.text);
            else if (m.type === "done") {
              w.terminate();
              resolveDone(m.code | 0);
            } else if (m.type === "error") {
              emitOutput(2, "[worker error] " + m.message + "\n");
              w.terminate();
              resolveDone(-1);
            }
          };
          w.onerror = (err) => {
            emitOutput(2, "[worker error] " + String(err.message || err) + "\n");
            w.terminate();
            resolveDone(-1);
          };
          w.postMessage(payload);
          workers.set(id, { worker: w, donePromise });
          return id;
        }

        return -1;
      },
      fc_host_join_worker: wrapSuspending(async (id) => {
        const entry = workers.get(id | 0);
        if (!entry) return -1;
        const code = await entry.donePromise;
        workers.delete(id | 0);
        return code | 0;
      }),
      fc_host_cpu_count() {
        if (isNode && nodeOs) return nodeOs.cpus().length >>> 0;
        return (typeof navigator !== "undefined" && navigator.hardwareConcurrency) ? (navigator.hardwareConcurrency >>> 0) : 1;
      },
      fc_host_stdin_read: wrapSuspending(async (dstPtr, dstCap) => {
        const cap = dstCap >>> 0;
        if (cap === 0) return 0;
        let chunk = stdinCarry;
        stdinCarry = null;
        if (!chunk) {
          if (options.onStdinRead) {
            chunk = await options.onStdinRead(cap);
          } else if (stdinChunks.length > 0) {
            chunk = stdinChunks.shift();
          } else if (!stdinClosed) {
            chunk = await new Promise((r) => stdinWaiters.push(r));
          }
        }
        if (!chunk || chunk.length === 0) return 0;
        if (chunk.length > cap) {
          stdinCarry = chunk.subarray(cap);
          chunk = chunk.subarray(0, cap);
        }
        return writeBytes(dstPtr, cap, chunk) | 0;
      }),
      fc_host_fs_read(pPtr, pLen, dPtr, dCap) {
        const np = normVfsPath(readStr(pPtr, pLen));
        const data = vfsFiles.get(np);
        if (!data) return -1;
        return writeBytes(dPtr, dCap, data) | 0;
      },
      fc_host_fs_write(pPtr, pLen, dPtr, dLen) {
        const np = normVfsPath(readStr(pPtr, pLen));
        const data = readBytes(dPtr, dLen).slice();
        vfsSetFile(np, data);
        if (typeof options.onVfsWrite === "function") options.onVfsWrite(np, data);
        return 0;
      },
      fc_host_fs_isdir(pPtr, pLen) {
        const np = normVfsPath(readStr(pPtr, pLen));
        return vfsDirs.has(np) ? 1 : 0;
      },
      fc_host_fs_exists(pPtr, pLen) {
        const np = normVfsPath(readStr(pPtr, pLen));
        return (vfsFiles.has(np) || vfsDirs.has(np)) ? 1 : 0;
      },
      fc_host_fs_size(pPtr, pLen) {
        const np = normVfsPath(readStr(pPtr, pLen));
        const data = vfsFiles.get(np);
        if (!data) return -1n;
        return BigInt(data.length);
      },
      fc_host_fs_mkdir(pPtr, pLen) {
        const np = normVfsPath(readStr(pPtr, pLen));
        vfsDirs.add(np);
        vfsEnsureParents(np);
        return 0;
      },
      fc_host_fs_listdir(pPtr, pLen, dPtr, dCap) {
        const dir = normVfsPath(readStr(pPtr, pLen));
        const seen = new Set();
        const addIfChild = (p) => {
          let rest = null;
          if (dir === ".") {
            if (!p.startsWith("/") && p !== ".") rest = p;
          } else if (dir === "/") {
            if (p.startsWith("/") && p.length > 1) rest = p.slice(1);
          } else if (p.startsWith(dir + "/")) {
            rest = p.slice(dir.length + 1);
          }
          if (!rest) return;
          const slash = rest.indexOf("/");
          seen.add(slash >= 0 ? rest.slice(0, slash) : rest);
        };
        for (const k of vfsFiles.keys()) addIfChild(k);
        for (const d of vfsDirs) addIfChild(d);
        const list = [...seen].sort().join("\n") + (seen.size ? "\n" : "");
        return writeBytes(dPtr, dCap, utf8Enc.encode(list)) | 0;
      },
      fc_host_fs_list_sources(pPtr, pLen, namesPtr, namesCap, bufPtr, bufCap) {
        const dir = normVfsPath(readStr(pPtr, pLen));
        const matches = [];
        for (const k of vfsFiles.keys()) {
          let base = null;
          if (dir === ".") {
            if (!k.startsWith("/") && !k.includes("/")) base = k;
          } else if (dir === "/") {
            if (k.startsWith("/") && !k.slice(1).includes("/")) base = k.slice(1);
          } else if (k.startsWith(dir + "/")) {
            const rest = k.slice(dir.length + 1);
            if (!rest.includes("/")) base = rest;
          }
          if (base && (base.endsWith(".fc") || base.endsWith(".fci"))) {
            matches.push(base);
          }
        }
        matches.sort();
        const dv = new DataView(getMem().buffer);
        const nMax = namesCap >>> 0;
        const bCap = bufCap >>> 0;
        let bUsed = 0;
        let count = 0;
        for (const full of matches) {
          if (count >= nMax) break;
          const eb = utf8Enc.encode(full);
          if (bUsed + eb.length > bCap) break;
          const dst = (bufPtr >>> 0) + bUsed;
          new Uint8Array(getMem().buffer, dst, eb.length).set(eb);
          const slot = (namesPtr >>> 0) + count * 8;
          dv.setUint32(slot, dst, true);
          dv.setUint32(slot + 4, eb.length, true);
          bUsed += eb.length;
          count++;
        }
        return count | 0;
      },
      fc_host_env_get(kPtr, kLen, dPtr, dCap) {
        const key = readStr(kPtr, kLen);
        const val = envMap.get(key);
        if (val === undefined) return -1;
        return writeBytes(dPtr, dCap, utf8Enc.encode(val)) | 0;
      },
    },
    ...(options.extraImports || {}),
  };

  return {
    imports,
    hasJSPI,
    setMemory(m) {
      if (!memory) memory = m;
    },
    getMemory() {
      return memory;
    },
    getStdout() {
      return stdoutBuf;
    },
    getStderr() {
      return stderrBuf;
    },
    vfsSetFile,
    pushStdin,
    closeStdin,
    close() {
      for (const s of streams.values()) s.close();
      streams.clear();
      if (browserWorkerBlobUrl) {
        URL.revokeObjectURL(browserWorkerBlobUrl);
        browserWorkerBlobUrl = null;
      }
    },
  };
}

/**
 * Compile, instantiate, initialize shared memory (if applicable), and run a
 * FinCore WebAssembly 3.0 module with full JSPI + SMP Worker support.
 */
export async function runFinCore(wasmSource, options = {}) {
  let bytes;
  if (wasmSource instanceof Uint8Array) {
    bytes = wasmSource;
  } else if (wasmSource instanceof ArrayBuffer) {
    bytes = new Uint8Array(wasmSource);
  } else if (typeof wasmSource === "string") {
    if (isNode && !wasmSource.startsWith("http://") && !wasmSource.startsWith("https://")) {
      const fs = await import("node:fs/promises");
      bytes = new Uint8Array(await fs.readFile(wasmSource));
    } else {
      const resp = await fetch(wasmSource);
      bytes = new Uint8Array(await resp.arrayBuffer());
    }
  } else {
    throw new TypeError("runFinCore expects Uint8Array, ArrayBuffer, file path, or URL");
  }

  const memInfo = inspectWasmMemoryImport(bytes);
  const wasmModule = await WebAssembly.compile(bytes);
  const host = await createFinCoreHost(wasmModule, memInfo, options);
  const instance = await WebAssembly.instantiate(wasmModule, host.imports);
  if (instance.exports.memory) {
    host.setMemory(instance.exports.memory);
  }
  if (typeof instance.exports._fc_init_memory === "function") {
    instance.exports._fc_init_memory();
  }

  const entryName = options.entry || "_start";
  if (typeof instance.exports[entryName] === "function") {
    const runAsync = wrapPromising(instance.exports[entryName]);
    await runAsync(...(options.args || []));
  }

  return {
    instance,
    module: wasmModule,
    host,
    stdout: host.getStdout(),
    stderr: host.getStderr(),
    shared: memInfo.shared,
    jspi: hasJSPI,
  };
}

// Direct CLI execution: `node finc_host.mjs app.wasm`
if (isNode && process.argv[1] && import.meta.url === "file://" + process.argv[1]) {
  const target = process.argv[2];
  if (!target) {
    console.error("usage: node finc_host.mjs <program.wasm>");
    process.exit(1);
  }
  runFinCore(target)
    .then(({ host }) => host.close())
    .catch((err) => {
      console.error(err);
      process.exit(1);
    });
}

// Headless Chrome over the DevTools protocol, for the perf tools in this folder. Not part of the
// site or the kit, and not in the build: nothing imports it but the scripts beside it.
//
// No dependencies: Node's own WebSocket (Node 22 and later; on Node 20 the scripts start
// themselves again with --experimental-websocket, see `needWebSocket`).
import { spawn, spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync } from 'node:fs'
import os from 'node:os'
import path from 'node:path'

const CHROME = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'

/** Call first thing in a script: on a Node without a global WebSocket the script is run again with one. */
export function needWebSocket() {
  if (globalThis.WebSocket) return
  const r = spawnSync(process.execPath, ['--experimental-websocket', '--no-warnings', ...process.argv.slice(1)], { stdio: 'inherit' })
  process.exit(r.status ?? 1)
}

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

/**
 * A mid-range Android phone (the owner's Redmi Note 10 Pro, as AGENTS.md has it): 393 × 780 CSS px
 * at 2.75, touch, an Android user agent, the processor slowed six times, real clocks.
 */
export const PHONE = {
  width: 393,
  height: 780,
  dpr: 2.75,
  cpu: 6,
  userAgent: 'Mozilla/5.0 (Linux; Android 13; M2101K6G) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
}

/**
 * A laptop: 1440 × 900 CSS px at 2, a mouse, the browser's own user agent, the processor as it is
 * (`cpu: 1`: nothing is slowed).
 */
export const DESKTOP = {
  width: 1440,
  height: 900,
  dpr: 2,
  cpu: 1,
  mobile: false,
}

/**
 * A browser that is already running, on `port` (a phone: `adb forward tcp:9222
 * localabstract:chrome_devtools_remote`). Closing leaves it running.
 */
export async function connect({ port = 9222 } = {}) {
  const version = await fetch(`http://127.0.0.1:${port}/json/version`).then((r) => r.json())
  return socketOf(version.webSocketDebuggerUrl, async () => {})
}

export async function launch({ port = 9390 + Math.floor(Math.random() * 400), flags = [] } = {}) {
  const profile = mkdtempSync(path.join(os.tmpdir(), 'lg-perf-'))
  const chrome = spawn(
    CHROME,
    [
      '--headless=new',
      `--remote-debugging-port=${port}`,
      `--user-data-dir=${profile}`,
      '--use-angle=metal',
      '--enable-gpu',
      '--ignore-gpu-blocklist',
      '--hide-scrollbars',
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-smooth-scrolling',
      '--force-color-profile=srgb',
      '--lang=en-US',
      ...flags,
      'about:blank',
    ],
    { stdio: 'ignore' },
  )
  let version
  for (let i = 0; i < 100 && !version; i++) {
    await sleep(150)
    version = await fetch(`http://127.0.0.1:${port}/json/version`).then((r) => r.json()).catch(() => null)
  }
  if (!version) throw new Error('Chrome did not start')
  return socketOf(version.webSocketDebuggerUrl, async (send) => {
    try {
      await send('Browser.close')
    } catch {}
    // (Chrome writes to its profile until it has gone: it is waited for, and the folder is let be if it still holds on.)
    const gone = new Promise((r) => (chrome.exitCode !== null ? r() : chrome.once('exit', r)))
    chrome.kill()
    await Promise.race([gone, sleep(3000)])
    try {
      rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 })
    } catch {}
  })
}

async function socketOf(url, shut) {
  const ws = new WebSocket(url)
  await new Promise((r, j) => {
    ws.addEventListener('open', r, { once: true })
    ws.addEventListener('error', j, { once: true })
  })
  let seq = 0
  const waiting = new Map()
  const listeners = new Set()
  ws.addEventListener('message', (e) => {
    const m = JSON.parse(typeof e.data === 'string' ? e.data : Buffer.from(e.data).toString())
    if (m.id) {
      const w = waiting.get(m.id)
      if (!w) return
      waiting.delete(m.id)
      m.error ? w.reject(new Error(`${w.method}: ${m.error.message}`)) : w.resolve(m.result)
    } else for (const fn of listeners) fn(m)
  })
  const send = (method, params = {}, sessionId) =>
    new Promise((resolve, reject) => {
      const id = ++seq
      waiting.set(id, { resolve, reject, method })
      ws.send(JSON.stringify({ id, method, params, sessionId }))
    })
  const close = async () => {
    await shut(send)
    try {
      ws.close()
    } catch {}
  }
  /** Protocol events (no id), for every session: `fn(message)`. Returns what stops listening. */
  const on = (fn) => (listeners.add(fn), () => listeners.delete(fn))
  return { send, on, close }
}

/**
 * A tab. `phone` puts it in the phone profile above (all but the processor: `throttle()` slows it,
 * once the page has loaded). `inject` runs before any script of the page. `patch` rewrites what
 * the server serves, for measuring only: `{ file: 'glass-sweep', replace: [[from, to], …] }` (`file`: part of the path)
 * (each `from` must be found exactly once, or the run stops).
 */
export async function openTab(browser, { phone = PHONE, theme = 'light', inject = [], patch = [] } = {}) {
  const { targetId } = await browser.send('Target.createTarget', { url: 'about:blank' })
  const { sessionId } = await browser.send('Target.attachToTarget', { targetId, flatten: true })
  const send = (method, params) => browser.send(method, params, sessionId)
  const handlers = new Map()
  const stop = browser.on((m) => {
    if (m.sessionId !== sessionId) return
    for (const fn of handlers.get(m.method) ?? []) fn(m.params)
  })
  const on = (method, fn) => {
    if (!handlers.has(method)) handlers.set(method, new Set())
    handlers.get(method).add(fn)
    return () => handlers.get(method).delete(fn)
  }
  await send('Page.enable')
  await send('Runtime.enable')
  // The site's analytics are not sent from a measuring browser.
  await send('Network.enable')
  await send('Network.setBlockedURLs', { urls: ['*v.akalan.dev*'] })
  if (phone) {
    const mobile = phone.mobile !== false
    await send('Emulation.setDeviceMetricsOverride', { width: phone.width, height: phone.height, deviceScaleFactor: phone.dpr, mobile })
    // (A desktop profile keeps the mouse and the browser's own user agent.)
    if (mobile) {
      await send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 })
      await send('Emulation.setUserAgentOverride', { userAgent: phone.userAgent, acceptLanguage: 'en-US', platform: 'Android' })
    }
  }
  await send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: theme }] })
  for (const source of inject) await send('Page.addScriptToEvaluateOnNewDocument', { source })
  const applied = new Map()
  if (patch.length) {
    await send('Fetch.enable', { patterns: patch.map((p) => ({ urlPattern: `*${p.file}*`, requestStage: 'Response' })) })
    on('Fetch.requestPaused', async (e) => {
      const p = patch.find((q) => new URL(e.request.url).pathname.includes(q.file))
      if (!p || e.responseStatusCode !== 200) return void send('Fetch.continueRequest', { requestId: e.requestId }).catch(() => {})
      const body = await send('Fetch.getResponseBody', { requestId: e.requestId })
      let text = body.base64Encoded ? Buffer.from(body.body, 'base64').toString() : body.body
      for (const [from, to] of p.replace) {
        const n = text.split(from).length - 1
        if (n !== 1) {
          console.error(`\npatch ${p.file}: ${JSON.stringify(from).slice(0, 80)} found ${n} times`)
          process.exit(2)
        }
        text = text.replace(from, () => to)
      }
      applied.set(p.file, (applied.get(p.file) ?? 0) + 1)
      const headers = e.responseHeaders.filter((h) => !/^(content-length|etag|content-encoding)$/i.test(h.name))
      await send('Fetch.fulfillRequest', { requestId: e.requestId, responseCode: 200, responseHeaders: headers, body: Buffer.from(text).toString('base64') }).catch(() => {})
    })
  }
  const evaluate = async (expression) => {
    const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true })
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text)
    return r.result.value
  }
  const tab = {
    send,
    on,
    evaluate,
    applied,
    async goto(url) {
      const loaded = new Promise((r) => {
        const off = on('Page.loadEventFired', () => (off(), r()))
      })
      await send('Page.navigate', { url })
      await loaded
    },
    async waitFor(expression, timeout = 30000) {
      const end = Date.now() + timeout
      while (Date.now() < end) {
        if (await evaluate(expression).catch(() => false)) return true
        await sleep(100)
      }
      throw new Error(`timed out waiting for ${expression}`)
    },
    throttle: (rate = phone?.cpu ?? 1) => send('Emulation.setCPUThrottlingRate', { rate }),
    async touch(type, x, y) {
      await send('Input.dispatchTouchEvent', { type, touchPoints: type === 'touchEnd' ? [] : [{ x, y, id: 1, radiusX: 4, radiusY: 4, force: 1 }] })
    },
    /** The mouse: `mouseMoved`, `mousePressed` or `mouseReleased` at a point of the viewport (the left button). */
    async mouse(type, x, y) {
      await send('Input.dispatchMouseEvent', { type, x, y, button: type === 'mouseMoved' ? 'none' : 'left', buttons: type === 'mousePressed' ? 1 : 0, clickCount: type === 'mouseMoved' ? 0 : 1 })
    },
    async close() {
      stop()
      await browser.send('Target.closeTarget', { targetId }).catch(() => {})
    },
  }
  return tab
}

/** A trace of what Chrome did, as its events (`Tracing` with a stream: nothing is lost). */
export const CATEGORIES = ['devtools.timeline', 'disabled-by-default-devtools.timeline', 'disabled-by-default-devtools.timeline.frame', 'blink', 'gpu', 'viz', 'toplevel', 'v8.execute', 'blink.user_timing']

/** `categories`: undefined adds the CPU profile (where the main thread's time went, by function); null leaves it out. */
export async function trace(tab, run, categories) {
  categories = categories === undefined ? [...CATEGORIES, 'disabled-by-default-v8.cpu_profiler'] : (categories ?? CATEGORIES)
  await tab.send('Tracing.start', { transferMode: 'ReturnAsStream', traceConfig: { includedCategories: categories, recordMode: 'recordContinuously' } })
  const result = await run()
  const done = new Promise((r) => {
    const off = tab.on('Tracing.tracingComplete', (e) => (off(), r(e.stream)))
  })
  await tab.send('Tracing.end')
  const stream = await done
  let text = ''
  for (;;) {
    const chunk = await tab.send('IO.read', { handle: stream, size: 4 << 20 })
    text += chunk.base64Encoded ? Buffer.from(chunk.data, 'base64').toString() : chunk.data
    if (chunk.eof) break
  }
  await tab.send('IO.close', { handle: stream })
  const parsed = JSON.parse(text)
  return { result, events: Array.isArray(parsed) ? parsed : parsed.traceEvents }
}

/**
 * Every category the kit's study reads (perf/kit): the timeline with its frames and stacks, the
 * compositor (cc, viz), the GPU process and its service side, V8 with its garbage collector and
 * the sampling profiler, loading, input latency, and the memory dumps.
 */
export const FULL = [
  ...CATEGORIES,
  'disabled-by-default-devtools.timeline.stack',
  'cc',
  'disabled-by-default-cc.debug',
  'disabled-by-default-gpu.service',
  'disabled-by-default-gpu.debug',
  'disabled-by-default-gpu.decoder',
  'disabled-by-default-viz.surface_id_flow',
  'disabled-by-default-viz.gpu_composite_time',
  'disabled-by-default-skia.gpu',
  'v8',
  'disabled-by-default-v8.gc',
  'disabled-by-default-v8.compile',
  'disabled-by-default-v8.cpu_profiler',
  'loading',
  'latencyInfo',
  'input',
  'benchmark',
  'rail',
  'disabled-by-default-memory-infra',
]

/**
 * A trace kept whole, as Chrome wrote it, gzipped into `file` (nothing parsed, nothing dropped:
 * open it in chrome://tracing, in ui.perfetto.dev or with perf/kit/report.mjs). `begin()` starts it
 * and returns what ends it; `dump: true` asks for a detailed memory dump first (GPU memory, by
 * owner, is in it).
 */
export async function traceToFile(tab, file, { categories = FULL, dump = true } = {}) {
  const { createWriteStream } = await import('node:fs')
  const { createGzip } = await import('node:zlib')
  await tab.send('Tracing.start', {
    transferMode: 'ReturnAsStream',
    // (The default buffer fills on the busier pages and the end of the run is dropped: 2 GB.)
    traceConfig: { includedCategories: categories, recordMode: 'recordAsMuchAsPossible', traceBufferSizeInKb: 2097152, memoryDumpConfig: { triggers: [] } },
  })
  return async () => {
    if (dump) await tab.send('Tracing.requestMemoryDump', { levelOfDetail: 'detailed' }).catch(() => {})
    const done = new Promise((r) => {
      const off = tab.on('Tracing.tracingComplete', (e) => (off(), r(e.stream)))
    })
    await tab.send('Tracing.end')
    const stream = await done
    const gz = createGzip({ level: 6 })
    const sink = createWriteStream(file)
    gz.pipe(sink)
    let bytes = 0
    for (;;) {
      const chunk = await tab.send('IO.read', { handle: stream, size: 4 << 20 })
      const buf = chunk.base64Encoded ? Buffer.from(chunk.data, 'base64') : Buffer.from(chunk.data)
      bytes += buf.length
      if (!gz.write(buf)) await new Promise((r) => gz.once('drain', r))
      if (chunk.eof) break
    }
    await tab.send('IO.close', { handle: stream })
    await new Promise((r) => (sink.once('close', r), gz.end()))
    return bytes
  }
}

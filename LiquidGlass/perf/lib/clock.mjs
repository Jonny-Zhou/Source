// The page's clock, taken over: time stands still until the measuring script steps it, a frame at
// a time, so two recordings of the same code show the same pictures. Injected before the page's
// own scripts (Page.addScriptToEvaluateOnNewDocument); used by sweep/frames.mjs and kit/frames.mjs.
//
// `clockSource({ epoch })`: with an epoch (ms since 1970) the calendar is fixed too: `Date.now()`
// and `new Date()` start from it, whatever the day the recording is made on (a demo that shows
// today's date or the hour would otherwise differ from one day to the next).
export const clockSource = ({ epoch = null } = {}) =>
  epoch === null
    ? CLOCK
    : CLOCK.replace('const t0 = nNow(), d0 = Date.now()', `const t0 = nNow(), d0 = ${Number(epoch)}`)
        .replace(
          '/*DATE*/',
          `const NDate = Date
  window.Date = class extends NDate { constructor(...a) { a.length ? super(...a) : super(d0 + vt) } static now() { return d0 + vt } }`,
        )
        // With the calendar fixed the clock is frozen from the first script on, so an animation is
        // first seen in the frame it was made in: it starts there, not at however many real
        // milliseconds it had already run when the clock came to look (that differs run to run).
        .replace('born.set(a, vt - (Number(a.currentTime) || 0))', 'born.set(a, vt)')
        // And the animations inside shadow roots are the clock's too (document.getAnimations() does
        // not list them: NumberFlow's digits would run in real time).
        .replace(
          'const call = (cb',
          `const roots = new Set()
  const attach = Element.prototype.attachShadow
  Element.prototype.attachShadow = function (...a) { const r = attach.apply(this, a); roots.add(new WeakRef(r)); return r }
  const everyAnimation = () => { const out = document.getAnimations(); for (const w of roots) { const r = w.deref(); if (!r) roots.delete(w); else if (r.isConnected) out.push(...r.getAnimations()) } return out }
  const call = (cb`,
        )
        .replaceAll('of document.getAnimations()', 'of everyAnimation()')

export const CLOCK = `(() => {
  if (window.__clock) return
  let seed = 7
  Math.random = () => { seed |= 0; seed = (seed + 0x6d2b79f5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296 }
  const nRaf = window.requestAnimationFrame.bind(window)
  const nNow = performance.now.bind(performance)
  let vt = 0, live = true, lastReal = nNow(), id = 1, syncing = false
  const t0 = nNow(), d0 = Date.now()
  const timers = new Map(), rafs = new Map(), born = new WeakMap(), done = new WeakSet(), hand = new WeakSet()
  performance.now = () => t0 + vt
  Date.now = () => d0 + vt
  /*DATE*/
  window.setTimeout = (cb, d, ...a) => { const i = id++; timers.set(i, { at: vt + Math.max(0, +d || 0), cb, a }); return i }
  window.setInterval = (cb, d, ...a) => { const i = id++; const every = Math.max(1, +d || 0); timers.set(i, { at: vt + every, cb, a, every }); return i }
  window.clearTimeout = window.clearInterval = (i) => { timers.delete(i) }
  window.requestAnimationFrame = (cb) => { const i = id++; rafs.set(i, cb); return i }
  window.cancelAnimationFrame = (i) => { rafs.delete(i) }
  // An animation the page pauses itself is the page's to drive (by its currentTime): the clock leaves it alone.
  const pause = Animation.prototype.pause
  Animation.prototype.pause = function () { if (!syncing) hand.add(this); return pause.call(this) }
  const call = (cb, ...a) => { try { typeof cb === 'function' && cb(...a) } catch (e) { console.error(e) } }
  const sync = () => {
    if (live) return
    syncing = true
    if (window.__probe) window.__probe.inClock = true
    for (const a of document.getAnimations()) {
      if (hand.has(a) || done.has(a) || a.playState === 'finished' || a.playState === 'idle') continue
      if (!born.has(a)) born.set(a, vt - (Number(a.currentTime) || 0))
      if (a.playState !== 'paused') a.pause()
      const t = vt - born.get(a)
      const end = a.effect ? a.effect.getComputedTiming().endTime : Infinity
      if (t >= Number(end)) { done.add(a); a.finish() } else a.currentTime = t
    }
    if (window.__probe) window.__probe.inClock = false
    syncing = false
  }
  const step = (ms) => {
    vt += ms
    for (let guard = 0; guard < 2000; guard++) {
      let next = null, key = 0
      for (const [k, t] of timers) if (t.at <= vt && (!next || t.at < next.at)) { next = t; key = k }
      if (!next) break
      if (next.every) next.at += next.every; else timers.delete(key)
      call(next.cb, ...next.a)
    }
    const run = [...rafs.values()]
    rafs.clear()
    for (const cb of run) call(cb, t0 + vt)
    sync()
  }
  const idle = () => new Promise((r) => { const c = new MessageChannel(); c.port1.onmessage = () => r(); c.port2.postMessage(0) })
  const loop = () => { const now = nNow(); if (live) step(Math.min(50, now - lastReal)); lastReal = now; nRaf(loop) }
  nRaf(loop)
  window.__clock = {
    freeze() {
      live = false
      // What runs by itself (the band's message, a shimmer) starts again from its beginning: where
      // it stood was a matter of real time, and two recordings must show the same.
      for (const a of document.getAnimations()) if (!hand.has(a) && a.playState === 'running') born.set(a, vt)
      // And the random numbers start again from the same seed (how many were drawn before was a matter of real time too).
      seed = 7
      sync()
    },
    thaw() { live = true; lastReal = nNow() },
    async frame(n, ms) { for (let i = 0; i < n; i++) { step(ms); await idle(); await idle() } await idle(); sync() },
  }
})()`

// Dynawall · by Neoblizz7x
import SwiftUI
import WebKit
import Combine

enum ModAPI {
    /// Injected into every mod before its own scripts run.
    static let js = #"""
    (function(){
      const L = {opt: [], sys: [], aud: [], med: [], rot: [], lyr: []};
      let lastMedia = 'null', lastShape = 'null';
      const can = p => window.vw.permissions.indexOf(p) >= 0;
      const ok = () => can('media.control');
      const setVar = (st, k, v) => { st.setProperty('--vw-' + k, v); st.setProperty('--dy-' + k, v); };
      const post = (t, c, a) => {
        try { window.webkit.messageHandlers.vw.postMessage({t: t, c: c, a: a === undefined ? null : a}); return true; }
        catch (e) { return false; }
      };
      const send = (c, a) => post('media', c, a);

      // ---- hooks: events (observe) and filters (modify what THIS mod sees). Both are local to the mod's page, no permission needed.
      const H = {}, F = {}, P = [];
      let loopOn = false, lastLine = -2, lastLineTrack = '', lastState = '', fired = '';
      const off = (e, f) => { const a = H[e]; if (a) { const i = a.indexOf(f); if (i >= 0) a.splice(i, 1); } };
      const emit = (e, d) => { (H[e] || []).slice().forEach(f => { try { f(d); } catch (x) { console.error(x); } }); };
      const on = (e, f) => {
        if (typeof f !== 'function') return () => {};
        (H[e] = H[e] || []).push(f);
        if (e === 'line' || e === 'tick') loop();
        return () => off(e, f);
      };
      const filt = (n, v, a, b) => {
        const fs = F[n]; if (!fs || !fs.length) return v;
        for (const f of fs.slice()) { try { const r = f(v, a, b); if (r !== undefined) v = r; } catch (x) { console.error(x); } }
        return v;
      };
      const hasF = n => !!(F[n] && F[n].length);
      const hooks = {
        // Events: 'media' 'track' 'play' 'pause' 'seek' 'artwork' 'lyrics' 'lyricsState' 'line' 'tick' + anything you emit() yourself.
        on: on, off: off, emit: emit,
        once(e, f) { const u = on(e, d => { u(); f(d); }); return u; },
        // Filters: 'media' (media) 'position' (seconds, media) 'lyrics' (lyrics, media) 'lyric' (lyric, media).
        // Return the new value (or nothing to keep it). Only this mod is affected.
        filter(n, f) { if (typeof f !== 'function') return () => {}; (F[n] = F[n] || []).push(f); return () => hooks.unfilter(n, f); },
        unfilter(n, f) { const a = F[n]; if (a) { const i = a.indexOf(f); if (i >= 0) a.splice(i, 1); } }
      };
      // One frame loop, only while somebody listens to 'line' or 'tick'.
      function loop() {
        if (loopOn) return; loopOn = true;
        const step = () => {
          requestAnimationFrame(step);
          const v = window.vw; if (!v || v.paused) return;
          const wantTick = H.tick && H.tick.length, wantLine = H.line && H.line.length;
          if (!wantTick && !wantLine) return;
          const m = v.media, l = v.lyric;
          if (wantTick) emit('tick', {media: m, lyric: l});
          if (wantLine) {
            const idx = l && l.synced ? l.index : -1, tid = m ? m.trackID : '';
            if (idx !== lastLine || tid !== lastLineTrack) { lastLine = idx; lastLineTrack = tid; emit('line', l ? Object.assign({trackID: tid}, l) : null); }
          }
        };
        requestAnimationFrame(step);
      }
      const fireMedia = () => {
        L.med.forEach(f => { try { f(window.vw.media); } catch (e) { console.error(e); } });
        emit('media', window.vw.media);
      };

      // ---- LRC text -> [{t, text}]
      const lrcTime = tag => { const m = /^(\d+):(\d+(?:[.:]\d+)?)$/.exec(tag.trim()); return m ? (+m[1]) * 60 + parseFloat(m[2].replace(':', '.')) : null; };
      const parseLRC = text => {
        const out = []; let shift = 0;
        String(text || '').split(/\r?\n/).forEach(raw => {
          let s = raw.trim(); const ts = [];
          while (s[0] === '[') {
            const c = s.indexOf(']'); if (c < 0) break;
            const tag = s.slice(1, c), t = lrcTime(tag);
            if (t === null) { if (/^offset:/i.test(tag)) shift = parseFloat(tag.slice(7)) || 0; if (!ts.length) return; break; }
            ts.push(t); s = s.slice(c + 1).trim();
          }
          if (!ts.length) return;
          ts.forEach(t => out.push({t: Math.max(0, t - shift / 1000), text: s}));
        });
        return out.sort((a, b) => a.t - b.t);
      };
      // anything a mod may hand over (LRC text, [{t,text}], {lines, synced, instrumental}) -> the shape of vw.lyrics
      const asLyrics = (x, id, src, dur) => {
        if (x === null || x === undefined || x === false) return null;
        if (typeof x === 'string') {
          const lines = parseLRC(x);
          if (lines.length) return {trackID: id, synced: true, instrumental: false, lines: lines, plain: lines.map(l => l.text).join('\n'), source: src, duration: dur || 0};
          const pl = x.split(/\r?\n/).map(t => t.trim()).filter(Boolean);
          return pl.length ? {trackID: id, synced: false, instrumental: false, lines: pl.map(t => ({t: 0, text: t})), plain: pl.join('\n'), source: src, duration: dur || 0} : null;
        }
        if (Array.isArray(x)) x = {lines: x};
        if (x.instrumental) return {trackID: id, synced: false, instrumental: true, lines: [], plain: '', source: src, duration: dur || 0};
        if (typeof x.lrc === 'string') return asLyrics(x.lrc, id, x.source || src, x.duration || dur);
        const lines = (x.lines || []).filter(l => l && l.text !== undefined).map(l => ({t: Math.max(0, +l.t || 0), text: String(l.text)}));
        if (!lines.length) return null;
        const synced = x.synced === undefined ? lines.some(l => l.t > 0) : !!x.synced;
        if (synced) lines.sort((a, b) => a.t - b.t);
        return {trackID: id, synced: synced, instrumental: false, lines: lines, plain: lines.map(l => l.text).join('\n'), source: x.source || src, duration: x.duration || dur || 0};
      };

      // Caps requestAnimationFrame to vw.fps (Settings > Performance), so a mod that draws 60 times a second
      // does not keep an Intel GPU busy. All callbacks of one frame share one decision.
      const raf0 = window.requestAnimationFrame.bind(window), caf0 = window.cancelAnimationFrame.bind(window);
      const rafLive = new Map();
      let rafSeq = 0, gateT = -1, gateOpen = true, lastFire = 0;
      window.requestAnimationFrame = cb => {
        const id = ++rafSeq;
        const step = t => {
          if (!rafLive.has(id)) return;
          if (t !== gateT) {
            gateT = t;
            const f = (window.vw && window.vw.fps) || 30;
            gateOpen = f >= 59 || t - lastFire >= 1000 / f - 2;
            if (gateOpen) lastFire = t;
          }
          if (gateOpen) { rafLive.delete(id); try { cb(t); } catch (e) { console.error(e); } }
          else rafLive.set(id, raf0(step));
        };
        rafLive.set(id, raf0(step));
        return id;
      };
      window.cancelAnimationFrame = id => { const r = rafLive.get(id); rafLive.delete(id); if (r !== undefined) caf0(r); };
      window.vw = {
        fps: 30,
        options: {},
        permissions: [],
        system: {cpu: 0, memory: 0, battery: null, charging: false},
        paused: false,
        audio: null,
        _media: null, _mediaBase: 0, _art: null, _ovr: null,
        get time() { return new Date(); },
        // The player's position is true at `_mediaBase` (a performance.now() time that Dynawall back-dates to when the player was
        // actually asked), and runs on from there at the playback rate. Read it every frame; it is never stale.
        get media() {
          const m = this._media;
          if (!m) return null;
          const rate = m.rate > 0 ? m.rate : 1;
          let p = m.position;
          if (m.playing) p += ((performance.now() - this._mediaBase) / 1000) * rate;
          let dur = m.duration, durSrc = dur > 0 ? 'player' : '';
          if (!(dur > 0) && !m.live) {   // the player gave no length: use the one the lyrics were timed for
            const Ly = this.lyrics;
            if (Ly && Ly.trackID === m.trackID && Ly.duration > 0) { dur = Ly.duration; durSrc = 'lyrics'; }
          }
          if (dur > 0) p = Math.min(dur, p);
          const a = this._art && this._art.id === m.trackID ? this._art : null;
          let out = {source: m.source, app: m.app, kind: m.kind, title: m.title, artist: m.artist, album: m.album,
                  playing: m.playing, duration: dur, durationSource: durSrc, position: Math.max(0, p), progress: dur > 0 ? Math.max(0, p) / dur : 0,
                  rate: rate, live: !!m.live,
                  trackID: m.trackID, url: m.url, canControl: m.canControl, canSeek: m.canSeek, isAd: m.isAd, estimated: !!m.estimated,
                  artwork: a ? a.url : null, color: a ? a.color : null, artworkAspect: a ? a.aspect : 1};
          if (this._ovr) out = Object.assign(out, this._ovr);
          if (hasF('position')) { const q = +filt('position', out.position, out); if (isFinite(q)) { out.position = Math.max(0, q); if (out.duration > 0) out.progress = Math.min(1, out.position / out.duration); } }
          if (hasF('media')) out = filt('media', out) || out;
          return out;
        },
        // Playback control. Needs "media.control" in the manifest permissions; returns false if it was not granted.
        player: {
          get allowed() { return ok(); },
          play() { return ok() && send('play'); },
          pause() { return ok() && send('pause'); },
          toggle() { return ok() && send('toggle'); },
          next() { return ok() && send('next'); },
          previous() { return ok() && send('previous'); },
          seek(sec) { return ok() && isFinite(sec) && send('seek', Math.max(0, +sec)); }
        },
        // Called when the track, play state or artwork changes (not on every position tick).
        onMedia(f) { L.med.push(f); },
        _artwork(a) { this._art = a || null; fireMedia(); emit('artwork', a || null); },
        // Lyrics of the playing song (found by Dynawall, no network access needed in the mod):
        //   vw.lyrics = null | {trackID, synced, instrumental, lines: [{t, text}], plain, source, offset, duration}
        //   vw.lyricsState = 'off' | 'idle' | 'searching' | 'found' | 'plain' | 'instrumental' | 'none' | 'ad'
        //   vw.lyric  = null | {synced, index, text, prev, next, start, end, progress}  (the line to show right now)
        //   vw.onLyrics(fn)  called when lyrics arrive or change (fn gets vw.lyrics)
        lyrics: null, lyricsState: 'idle', _lyOff: 0,
        get lyric() {
          const l = this.lyrics, m = this.media;
          if (!l || !m || l.trackID !== m.trackID) return null;
          let out;
          if (!l.synced || !l.lines.length) out = {synced: false, index: -1, text: '', prev: '', next: '', start: 0, end: 0, progress: 0};
          else {
            const ls = l.lines, p = m.position + this._lyOff;
            let lo = 0, hi = ls.length - 1, i = -1;
            while (lo <= hi) { const mid = (lo + hi) >> 1; if (ls[mid].t <= p) { i = mid; lo = mid + 1; } else hi = mid - 1; }
            const cur = i >= 0 ? ls[i] : null, nx = ls[i + 1] || null;
            const start = cur ? cur.t : 0, end = nx ? nx.t : (m.duration > start ? m.duration : start + 5);
            out = {synced: true, index: i, text: cur ? cur.text : '', prev: i > 0 ? ls[i - 1].text : '', next: nx ? nx.text : '',
                   start: start, end: end, progress: Math.max(0, Math.min(1, (p - start) / Math.max(0.01, end - start)))};
          }
          return hasF('lyric') ? (filt('lyric', out, m) || out) : out;
        },
        onLyrics(f) { L.lyr.push(f); },
        _lyrics(l, off, st) {
          let x = l ? Object.assign({offset: off || 0}, l) : null;
          if (hasF('lyrics')) { const r = filt('lyrics', x, this._media ? this.media : null); if (r !== undefined) x = r; }
          this.lyrics = x; this._lyOff = +off || 0;
          const state = st || (x ? (x.instrumental ? 'instrumental' : x.synced ? 'found' : 'plain') : 'none');
          const stateChanged = state !== this.lyricsState; this.lyricsState = state;
          L.lyr.forEach(f => { try { f(this.lyrics); } catch (e) { console.error(e); } });
          emit('lyrics', this.lyrics);
          if (stateChanged) emit('lyricsState', state);
          if (state === 'searching' && this._media) triedProviders.delete(this._media.trackID);
          if (state === 'none') runProviders();
        },
        onOptionChanged(f) { L.opt.push(f); },
        onUpdate(f) { L.sys.push(f); },
        onAudio(f) { L.aud.push(f); },
        _audio(a) {
          this.audio = a ? {bands: a.b, wave: a.w, level: a.l, bass: a.ba, mid: a.m, treble: a.t} : null;
          L.aud.forEach(f => f(this.audio));
        },
        glass: null, fonts: [],
        // Rotation (degrees) chosen in Settings or the manifest, and the box the page lives in.
        // The web view is bigger than `stage` by `margin` px on every side, so rotated content is not cut off.
        rotation: {x: 0, y: 0, z: 0, perspective: 1000, mode: 'app'},
        stage: {width: 0, height: 0, margin: 0},
        onRotation(f) { L.rot.push(f); },
        _setRotation(r, st) {
          this.rotation = r; this.stage = st;
          const root = document.documentElement; if (!root) return;
          const s = root.style;
          setVar(s, 'rot-x', r.x + 'deg'); setVar(s, 'rot-y', r.y + 'deg'); setVar(s, 'rot-z', r.z + 'deg');
          setVar(s, 'perspective', r.perspective + 'px');
          setVar(s, 'stage-margin', st.margin + 'px'); setVar(s, 'stage-w', st.width + 'px'); setVar(s, 'stage-h', st.height + 'px');
          const ID = 'dy-stage-style';
          let el = document.getElementById(ID);
          const rotated = r.mode !== 'mod' && (r.x || r.y || r.z);
          if (st.margin > 0 || rotated) {
            if (!el) { el = document.createElement('style'); el.id = ID; root.appendChild(el); }
            el.textContent = 'html{position:absolute !important;left:' + st.margin + 'px;top:' + st.margin + 'px;width:' + st.width +
              'px;height:' + st.height + 'px;margin:0 !important;overflow:hidden !important;' +
              (rotated ? 'transform-origin:50% 50%;transform:perspective(' + r.perspective + 'px) rotateX(' + r.x + 'deg) rotateY(' + r.y + 'deg) rotateZ(' + r.z + 'deg);' : '') + '}';
          } else if (el) { el.remove(); }
          L.rot.forEach(f => { try { f(r); } catch (e) { console.error(e); } });
        },
        _setGlass(g) {
          this.glass = g;
          const r = document.documentElement; if (!r) return;
          const s = r.style;
          if (g) {
            const h = (g.tint || '#FFFFFF').replace('#', '');
            const n = parseInt(h, 16) || 0xFFFFFF;
            setVar(s, 'radius', g.corner + 'px');
            setVar(s, 'glass', g.style);
            setVar(s, 'tint', 'rgba(' + ((n >> 16) & 255) + ',' + ((n >> 8) & 255) + ',' + (n & 255) + ',' + g.tintOpacity + ')');
            setVar(s, 'rim', 'rgba(255,255,255,' + Math.min(1, (g.style === 'frosted' ? 0.5 : 0.95) * g.highlight * (0.4 + g.border)) + ')');
            setVar(s, 'edge', 'rgba(0,0,0,' + (0.32 * g.border) + ')');
            setVar(s, 'sheen', g.style === 'liquid'
              ? 'linear-gradient(135deg, rgba(255,255,255,0.55), rgba(255,255,255,0.08))'
              : 'linear-gradient(transparent, transparent)');
          } else {
            ['radius','glass','tint','rim','edge','sheen','backdrop','bd-size','bd-pos']
              .forEach(k => { s.removeProperty('--vw-' + k); s.removeProperty('--dy-' + k); });
          }
          this._glassText(!!g);
        },
        _setBackdrop(url, r) {
          const s = document.documentElement && document.documentElement.style; if (!s) return;
          setVar(s, 'backdrop', 'url(' + url + ')');
          setVar(s, 'bd-size', r.sw + 'px ' + r.sh + 'px');
          setVar(s, 'bd-pos', (-r.x) + 'px ' + (-r.y) + 'px');
        },
        _glassText(on) {
          const ID = 'vw-glass-style';
          const old = document.getElementById(ID);
          if (!on) {
            if (old) old.remove();
            if (this._obs) { this._obs.disconnect(); this._obs = null; }
            document.querySelectorAll('.vw-glass-text').forEach(e => e.classList.remove('vw-glass-text'));
            return;
          }
          if (!old) {
            const st = document.createElement('style'); st.id = ID;
            st.textContent = '.vw-glass-text{color:transparent !important;-webkit-text-fill-color:transparent !important;' +
              'background-image:linear-gradient(var(--vw-tint),var(--vw-tint)),var(--vw-sheen),var(--vw-backdrop,linear-gradient(rgba(128,128,128,.5),rgba(128,128,128,.5)));' +
              'background-size:100% 100%,100% 100%,var(--vw-bd-size,100% 100%);' +
              'background-position:0 0,0 0,var(--vw-bd-pos,0 0);' +
              'background-attachment:scroll,scroll,fixed;background-repeat:no-repeat;' +
              '-webkit-background-clip:text;background-clip:text;text-shadow:none !important;' +
              'filter:drop-shadow(-0.8px -0.9px 0 var(--vw-rim)) drop-shadow(0.8px 1px 0 var(--vw-edge));}';
            document.documentElement.appendChild(st);
          }
          const skip = {SCRIPT:1, STYLE:1, TITLE:1, HEAD:1, META:1, CANVAS:1};
          const mark = el => {
            if (!el || el.nodeType !== 1 || skip[el.tagName] || el.classList.contains('vw-glass-text')) return;
            for (const n of el.childNodes) if (n.nodeType === 3 && n.nodeValue.trim()) { el.classList.add('vw-glass-text'); return; }
          };
          const markAll = root => { mark(root); root.querySelectorAll && root.querySelectorAll('*').forEach(mark); };
          markAll(document.body || document.documentElement);
          if (!this._obs) {
            this._obs = new MutationObserver(ms => {
              for (const m of ms) {
                if (m.type === 'characterData') mark(m.target.parentElement);
                else { m.addedNodes.forEach(n => n.nodeType === 1 ? markAll(n) : mark(n.parentElement)); mark(m.target); }
              }
            });
            this._obs.observe(document.documentElement, {childList: true, subtree: true, characterData: true});
          }
        },
        _fontCSS(css) {
          if (!css) return;
          const add = () => { const e = document.createElement('style'); e.textContent = css; document.documentElement.appendChild(e); };
          if (document.documentElement) add(); else document.addEventListener('DOMContentLoaded', add);
        },
        _setOptions(o) { this.options = o; L.opt.forEach(f => f(o)); },
        _update(s) {
          this.system = s.system; this.paused = s.paused;
          const k = JSON.stringify(s.media || null);
          if (k !== lastMedia) {
            lastMedia = k;
            const prev = this._media, before = prev ? this.media : null;
            const m = s.media || null;
            this._media = m;
            // back-date the clock to the moment the player was asked (m.at, epoch ms), so a slow reply does not make lyrics late
            const age = m && m.at ? Math.max(0, Math.min(15000, Date.now() - m.at)) : 0;
            this._mediaBase = performance.now() - age;
            const shape = m ? [m.source, m.trackID, m.title, m.artist, m.playing, m.isAd, m.canControl].join('|') : 'null';
            const trackChanged = !prev !== !m || (prev && m && prev.trackID !== m.trackID);
            if (!trackChanged && prev && m && before) {
              const now = this.media;
              if (prev.playing === m.playing && Math.abs(now.position - before.position) > 1.5) emit('seek', {from: before.position, to: now.position, media: now});
            }
            if (shape !== lastShape) {
              lastShape = shape; fireMedia();
              if (trackChanged) { emit('track', this.media); lastLine = -2; }
              else if (prev && m && prev.playing !== m.playing) emit(m.playing ? 'play' : 'pause', this.media);
            }
          }
          L.sys.forEach(f => f(this.system));
        },
      };
      window.dy = window.vw;   // Dynawall name for the same API; `vw` keeps working for existing mods

      // ---- providers a mod can register: asked when Dynawall's own search found no lyrics for the song
      const triedProviders = new Set();
      async function runProviders() {
        const v = window.vw, m0 = v._media;
        if (!m0 || !P.length || triedProviders.has(m0.trackID)) return;
        const id = m0.trackID; triedProviders.add(id);
        for (const p of P.slice()) {
          try {
            const r = await p.fn(v.media);
            if (!v._media || v._media.trackID !== id) return;       // the song changed while waiting
            const info = asLyrics(r, id, p.name, 0);
            if (info) { ports.lyrics.provide(info, {trackID: id, source: p.name}); return; }
          } catch (e) { console.error(e); }
        }
      }

      // ---- ports: the extension surface for mod developers (window.dy.ports, also window.dy.hooks)
      // Reading and local changes need no permission. Changes that every mod sees need a manifest permission:
      //   "lyrics.write" (provide / setOffset / clear / retry),  "bus" (publish / subscribe),  "media.control" (player).
      const subs = {};
      const ports = {
        version: 2,
        hooks: hooks,
        has(feature) { return ['hooks', 'filters', 'lyrics.provide', 'lyrics.provider', 'bus', 'media.override', 'clock.at', 'lyrics.state'].indexOf(feature) >= 0; },
        media: {
          get() { return window.vw.media; },
          onChange(f) { return hooks.on('media', f); },
          // This mod only: shift the position it sees (seconds), or replace fields of media (title, artist, ...). null removes it.
          setLocalOffset(sec) { const o = +sec || 0; hooks.unfilter('position', ports._posF); ports._posF = null; if (o) { ports._posF = p => p + o; hooks.filter('position', ports._posF); } return o; },
          override(patch) { window.vw._ovr = patch && typeof patch === 'object' ? Object.assign({}, patch) : null; fireMedia(); },
          player: window.vw.player
        },
        lyrics: {
          get() { return window.vw.lyrics; },
          current() { return window.vw.lyric; },
          get state() { return window.vw.lyricsState; },
          onChange(f) { return hooks.on('lyrics', f); },
          onLine(f) { return hooks.on('line', f); },
          parseLRC: parseLRC,
          // the line that is current at `sec` (seconds), for any time you like (for example to show upcoming lines)
          lineAt(sec) {
            const l = window.vw.lyrics; if (!l || !l.synced) return null;
            const ls = l.lines; let lo = 0, hi = ls.length - 1, i = -1;
            while (lo <= hi) { const mid = (lo + hi) >> 1; if (ls[mid].t <= sec) { i = mid; lo = mid + 1; } else hi = mid - 1; }
            return i < 0 ? null : {index: i, t: ls[i].t, text: ls[i].text};
          },
          getOffset() { return window.vw._lyOff; },
          // Global (every mod and Settings > Media > Timing): seconds, positive = lines appear earlier. Needs "lyrics.write".
          setOffset(sec) { return can('lyrics.write') && isFinite(sec) && post('lyrics', 'offset', {value: +sec}); },
          // Global: give Dynawall the lyrics of a song. `x` is LRC text, [{t, text}], or {lines, synced, instrumental, source, duration}.
          // Needs "lyrics.write". Without it the lyrics are applied to this mod only. Returns true when sent / applied.
          provide(x, opt) {
            opt = opt || {};
            const m = window.vw._media, id = opt.trackID || (m && m.trackID); if (!id) return false;
            const info = asLyrics(x, id, opt.source || 'Mod', opt.duration || (m && m.duration) || 0);
            if (!info) return false;
            if (!can('lyrics.write')) {   // local only
              if (m && m.trackID === id) window.vw._lyrics(info, window.vw._lyOff, info.instrumental ? 'instrumental' : info.synced ? 'found' : 'plain');
              return true;
            }
            return post('lyrics', 'provide', {trackID: id, lines: info.lines, synced: info.synced, instrumental: info.instrumental,
                                                source: info.source, duration: info.duration});
          },
          // Global: drop what a mod provided for this song and let Dynawall search again. Needs "lyrics.write".
          clear() { const m = window.vw._media; return can('lyrics.write') && !!m && post('lyrics', 'clear', {trackID: m.trackID}); },
          retry() { return can('lyrics.write') && post('lyrics', 'retry', {}); },
          // fn(media) may return (or resolve to) lyrics in any of the provide() shapes, or nothing. Asked when Dynawall found none.
          registerProvider(name, fn) {
            if (typeof fn !== 'function') return () => {};
            const p = {name: String(name || 'Mod'), fn: fn}; P.push(p);
            if (window.vw.lyricsState === 'none') { triedProviders.delete(window.vw._media && window.vw._media.trackID); runProviders(); }
            return () => { const i = P.indexOf(p); if (i >= 0) P.splice(i, 1); };
          }
        },
        // Messages between mods. Needs "bus". Data must be JSON (64 KB max). A mod does not receive its own messages.
        bus: {
          publish(topic, data) { return can('bus') && typeof topic === 'string' && post('bus', 'pub', {topic: topic, data: data === undefined ? null : data}); },
          subscribe(topic, f) {
            if (!can('bus') || typeof f !== 'function') return () => {};
            (subs[topic] = subs[topic] || []).push(f);
            return () => { const a = subs[topic]; if (a) { const i = a.indexOf(f); if (i >= 0) a.splice(i, 1); } };
          },
          _in(msg) {
            [subs[msg.topic] || [], subs['*'] || []].forEach(a => a.slice().forEach(f => { try { f(msg.data, {topic: msg.topic, from: msg.from}); } catch (e) { console.error(e); } }));
          }
        }
      };
      window.vw.hooks = hooks; window.vw.ports = ports; window.vw.apiVersion = 2;
      window.vw._bus = msg => ports.bus._in(msg);
      document.addEventListener('DOMContentLoaded', () => window.vw._setGlass(window.vw.glass));
    })();
    """#

    static let blockNet = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#

    static func json(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }
}

struct ModWebView: NSViewRepresentable {
    let mod: InstalledMod
    let instance: ModInstance
    var origin: CGPoint = .zero          // top-left of the mod on the screen
    var screenSize: CGSize = .zero
    var rotation = ModRotation()
    var margin: CGFloat = 0              // extra room around the mod's box, so rotated content isn't clipped
    var stageSize: CGSize = .zero        // the mod's own box (what the page lays itself out in)

    private func rotationDict() -> [String: Any] {
        ["x": rotation.x, "y": rotation.y, "z": rotation.z, "perspective": rotation.perspective, "mode": rotation.mode] as [String: Any]
    }
    private func stageDict() -> [String: Any] {
        ["width": Double(stageSize.width), "height": Double(stageSize.height), "margin": Double(margin)] as [String: Any]
    }
    /// Used only to notice when something changed.
    private func rotationJSON() -> String { ModAPI.json(rotationDict()) + ModAPI.json(stageDict()) }
    /// "rotation, stage" arguments for vw._setRotation(r, s)
    private func rotationArgs() -> String { ModAPI.json(rotationDict()) + ", " + ModAPI.json(stageDict()) }

    private func optionsJSON() -> String {
        var d: [String: Any] = [:]
        for o in mod.manifest.options ?? [] { d[o.id] = (instance.options[o.id] ?? o.defaultValue).any }
        return ModAPI.json(d)
    }

    private func glassJSON() -> String {
        guard let g = instance.glass, g.isOn, let d = try? JSONEncoder().encode(g),
              let s = String(data: d, encoding: .utf8) else { return "null" }
        return s
    }

    /// Imported fonts this mod can use: the ones it declares plus the ones chosen in its font options.
    private func fontCSS() -> String {
        var fams = mod.manifest.fonts ?? []
        for o in mod.manifest.options ?? [] where o.type == "font" {
            if case .s(let v)? = instance.options[o.id], !v.isEmpty { fams.append(v) }
            else if case .s(let v) = o.defaultValue, !v.isEmpty { fams.append(v) }
        }
        return FontLibrary.shared.webCSS(for: fams)
    }

    private func familiesJSON() -> String { ModAPI.json(FontLibrary.shared.fonts.flatMap { $0.families }) }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let ucc = WKUserContentController()
        let first = optionsJSON()
        let fcss = fontCSS(), gj = glassJSON()
        ucc.addUserScript(WKUserScript(source: ModAPI.js + "\nvw.options = \(first); vw.permissions = \(ModAPI.json(mod.manifest.permissions ?? [])); vw.glass = \(gj); vw.fonts = \(familiesJSON()); vw._fontCSS(\(ModAPI.json([fcss]))[0]); vw.fps = \(Int(SettingsStore.shared.perf.modFPS)); vw._setRotation(\(rotationArgs())); document.addEventListener('DOMContentLoaded', () => vw._setRotation(vw.rotation, vw.stage));",
                                       injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let conf = WKWebViewConfiguration()
        conf.userContentController = ucc
        context.coordinator.canControl = mod.manifest.permissions?.contains("media.control") == true
        context.coordinator.canLyrics = mod.manifest.permissions?.contains("lyrics.write") == true
        context.coordinator.canBus = mod.manifest.permissions?.contains("bus") == true
        context.coordinator.modID = mod.id
        ucc.add(context.coordinator, name: "vw")
        let web = WKWebView(frame: .zero, configuration: conf)
        web.setValue(false, forKey: "drawsBackground")   // transparent
        context.coordinator.attach(web)
        context.coordinator.lastOptions = first
        context.coordinator.lastGlass = gj
        context.coordinator.lastFonts = fcss
        context.coordinator.lastRotation = rotationJSON()
        context.coordinator.lastFPS = SettingsStore.shared.perf.modFPS

        let url = mod.entryURL, dir = mod.dir
        if mod.manifest.permissions?.contains("network") == true {
            web.loadFileURL(url, allowingReadAccessTo: dir)
        } else {
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "vw-block-net", encodedContentRuleList: ModAPI.blockNet) { list, _ in
                if let list = list { ucc.add(list) }
                web.loadFileURL(url, allowingReadAccessTo: dir)
            }
        }
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let now = optionsJSON()
        if now != context.coordinator.lastOptions {
            context.coordinator.lastOptions = now
            web.evaluateJavaScript("window.vw && vw._setOptions(\(now))")
        }
        context.coordinator.glass = instance.glass.flatMap { $0.isOn ? $0 : nil }
        context.coordinator.origin = origin
        context.coordinator.screen = screenSize
        let g = glassJSON()
        if g != context.coordinator.lastGlass {
            context.coordinator.lastGlass = g
            web.evaluateJavaScript("window.vw && vw._setGlass(\(g))")
        }
        let fps = SettingsStore.shared.perf.modFPS
        if fps != context.coordinator.lastFPS {
            context.coordinator.lastFPS = fps
            web.evaluateJavaScript("window.vw && (vw.fps = \(Int(fps)))")
        }
        let rj = rotationJSON()
        if rj != context.coordinator.lastRotation {
            context.coordinator.lastRotation = rj
            web.evaluateJavaScript("window.vw && vw._setRotation(\(rotationArgs()))")
        }
        let fc = fontCSS()
        if fc != context.coordinator.lastFonts {
            context.coordinator.lastFonts = fc
            web.evaluateJavaScript("window.vw && vw._fontCSS(\(ModAPI.json([fc]))[0])")
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        /// Every live mod page, so the message bus can reach them (weak: a closed mod drops out by itself).
        static let live = NSHashTable<Coordinator>.weakObjects()
        weak var web: WKWebView?
        var modID = ""
        var canControl = false
        var canLyrics = false         // "lyrics.write": change lyrics / timing for every mod
        var canBus = false            // "bus": talk to other mods
        private var sentArt = ""
        private var sentLyrics = ""
        private var pendingLyrics: String?
        var lastFPS = 0.0
        private var pendingArt: String?
        var lastOptions = ""
        var lastGlass = ""
        var lastFonts = ""
        var lastRotation = ""
        var glass: GlassConfig?
        var origin = CGPoint.zero
        var screen = CGSize.zero
        private var feeding = false
        private var feedTimer: Timer?

        deinit { feedTimer?.invalidate() }

        /// Every glassFeedSeconds (Settings > Performance), sends the mod a blurred picture of the wallpaper behind it so glass text can show it.
        private func feed() {
            guard let g = glass, !feeding, screen.width > 0, !SystemMonitor.shared.paused,
                  let web = web, let win = web.window as? WallpaperWindow, let url = win.back.currentURL else { return }
            feeding = true
            let sz = screen, o = origin
            BackdropRenderer.shared.render(url: url, secs: win.back.currentSeconds, screen: sz, blur: g.blur) { [weak self] data in
                self?.feeding = false
                guard let data = data, let web = self?.web else { return }
                let r = ModAPI.json(["sw": Double(sz.width), "sh": Double(sz.height), "x": Double(o.x), "y": Double(o.y)])
                web.evaluateJavaScript("window.vw && vw._setBackdrop(\(ModAPI.json([data]))[0], \(r))")
            }
        }
        private var bag = Set<AnyCancellable>()

        /// Messages from the page. Every kind is checked against the permissions the mod declared in its manifest:
        /// "media.control" (player), "lyrics.write" (lyrics / timing for everyone), "bus" (talk to other mods).
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let d = m.body as? [String: Any], let t = d["t"] as? String else { return }
            let arg = d["a"] as? [String: Any] ?? [:]
            switch t {
            case "media":
                guard canControl, let cmd = d["c"] as? String else { return }
                NowPlayingMonitor.shared.send(name: cmd, arg: (d["a"] as? NSNumber)?.doubleValue)
            case "lyrics":
                guard canLyrics, let cmd = d["c"] as? String else { return }
                handleLyrics(cmd, arg)
            case "bus":
                guard canBus, let topic = arg["topic"] as? String, !topic.isEmpty, topic.count <= 80 else { return }
                let msg = ["topic": topic, "from": modID, "data": arg["data"] ?? NSNull()] as [String: Any]
                let json = ModAPI.json(msg)
                guard json.utf8.count <= 65_536 else { return }
                for other in Coordinator.live.allObjects where other !== self && other.canBus {
                    other.web?.evaluateJavaScript("window.vw && vw._bus && vw._bus(\(json))")
                }
            default:
                break
            }
        }

        private func handleLyrics(_ cmd: String, _ a: [String: Any]) {
            let mon = LyricsMonitor.shared
            switch cmd {
            case "offset":
                if let v = (a["value"] as? NSNumber)?.doubleValue, v.isFinite { mon.offset = max(-10, min(10, v)) }
            case "retry":
                mon.retry()
            case "clear":
                if let id = a["trackID"] as? String, !id.isEmpty { mon.clearOverride(trackID: id) }
            case "provide":
                guard let id = a["trackID"] as? String, !id.isEmpty, id.count <= 300 else { return }
                let src = String((a["source"] as? String ?? "Mod").prefix(40))
                var dur = (a["duration"] as? NSNumber)?.doubleValue ?? 0
                if !dur.isFinite || dur < 0 { dur = 0 }
                if a["instrumental"] as? Bool == true {
                    mon.provide(LyricsInfo(trackID: id, synced: false, instrumental: true, lines: [], plain: "", source: src, duration: dur))
                    return
                }
                guard let arr = a["lines"] as? [[String: Any]], !arr.isEmpty, arr.count <= 4000 else { return }
                var lines: [LyricLine] = []
                for e in arr {
                    guard let text = e["text"] as? String else { continue }
                    let t = (e["t"] as? NSNumber)?.doubleValue ?? 0
                    lines.append(LyricLine(t: (t.isFinite && t > 0) ? t : 0, text: String(text.prefix(500))))
                }
                guard !lines.isEmpty else { return }
                let synced = (a["synced"] as? Bool) ?? lines.contains { $0.t > 0 }
                if synced { lines.sort { $0.t < $1.t } }
                mon.provide(LyricsInfo(trackID: id, synced: synced, instrumental: false, lines: lines,
                                       plain: lines.map { $0.text }.joined(separator: "\n"), source: src, duration: dur))
            default:
                break
            }
        }

        /// Sends the current cover art to the page when it changed (and the page is ready to take it).
        func pushArtwork() {
            guard let web = web else { return }
            let art = NowPlayingMonitor.shared.artwork
            let key = art?.id ?? ""
            guard key != sentArt, pendingArt != key else { return }
            pendingArt = key
            let arg = art.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? "null"
            web.evaluateJavaScript("window.vw ? (vw._artwork(\(arg)), 1) : 0") { [weak self] r, _ in
                self?.pendingArt = nil
                if (r as? NSNumber)?.intValue == 1 { self?.sentArt = key }
            }
        }

        func pushLyrics() {
            guard let web = web else { return }
            let mon = LyricsMonitor.shared
            let l = mon.lyrics
            let off = mon.offset
            let st = mon.state
            // anything that changes what a mod would show must change the key
            let key = [l?.trackID ?? "", String(l?.lines.count ?? 0), l?.source ?? "", String(l?.plain.utf8.count ?? 0),
                       String(l?.duration ?? 0), String(off), st].joined(separator: "|")
            guard key != sentLyrics, pendingLyrics != key else { return }
            pendingLyrics = key
            let arg = l.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? "null"
            web.evaluateJavaScript("window.vw ? (vw._lyrics(\(arg), \(off), \(ModAPI.json([st]))[0]), 1) : 0") { [weak self] r, _ in
                self?.pendingLyrics = nil
                if (r as? NSNumber)?.intValue == 1 { self?.sentLyrics = key }
            }
        }

        func attach(_ w: WKWebView) {
            web = w
            Coordinator.live.add(self)
            let secs = max(0.5, SettingsStore.shared.perf.glassFeedSeconds)
            let t = Timer(timeInterval: secs, repeats: true) { [weak self] _ in self?.feed() }
            t.tolerance = secs * 0.25
            RunLoop.main.add(t, forMode: .common)
            feedTimer = t
            let m = SystemMonitor.shared
            Publishers.CombineLatest3(m.$stats, m.$paused, NowPlayingMonitor.shared.$media)
                .sink { [weak self] stats, paused, media in
                    guard let self = self, let web = self.web,
                          let data = try? JSONEncoder().encode(stats),
                          let s = String(data: data, encoding: .utf8) else { return }
                    let mj = media.flatMap { try? JSONEncoder().encode($0) }
                        .flatMap { String(data: $0, encoding: .utf8) } ?? "null"
                    web.evaluateJavaScript("window.vw && vw._update({system:\(s),paused:\(paused),media:\(mj)})")
                    self.pushArtwork()
                    self.pushLyrics()
                }
                .store(in: &bag)
            LyricsMonitor.shared.$lyrics
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.pushLyrics() }
                .store(in: &bag)
            LyricsMonitor.shared.$offset
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.pushLyrics() }
                .store(in: &bag)
            LyricsMonitor.shared.$state
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.pushLyrics() }
                .store(in: &bag)
            NowPlayingMonitor.shared.$artwork
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.pushArtwork() }
                .store(in: &bag)
            AudioAnalyzer.shared.$json
                .sink { [weak self] j in
                    self?.web?.evaluateJavaScript("window.vw && vw._audio(\(j ?? "null"))")
                }
                .store(in: &bag)
        }
    }
}

struct ModLayerView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var library: ModLibrary
    let layer: ModLayer
    var backdrop: BackdropModel? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(store.mods.filter { $0.enabled && $0.layer == layer }) { inst in
                    if let mod = library.mod(inst.modID) {
                        item(inst, mod, geo.size)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    @ViewBuilder private func item(_ inst: ModInstance, _ mod: InstalledMod, _ size: CGSize) -> some View {
        let fill = inst.fill == true
        let g = fill ? nil : inst.glass.flatMap { $0.isOn ? $0 : nil }
        let panel = g.flatMap { $0.panel ? $0 : nil }
        let w = fill ? size.width : CGFloat(inst.w)
        let h = fill ? size.height : CGFloat(inst.h)
        let cx = fill ? size.width / 2 : size.width * CGFloat(inst.x)
        let cy = fill ? size.height / 2 : size.height * CGFloat(inst.y)
        let pad = CGFloat(panel?.padding ?? 0)
        let bw = max(1, w - 2 * pad), bh = max(1, h - 2 * pad)          // the page's own box
        let rot = inst.rot ?? mod.manifest.rotation ?? ModRotation()
        // The web view is the "invisible box" that clips. It is made bigger than the page by `m` on every side
        // (same centre), so a rotated page, or a mod that rotates itself, has room to draw.
        let m = fill ? CGFloat(0) : CGFloat(rot.margin(w: Double(bw), h: Double(bh)))
        ZStack {
            if let p = panel { GlassBackground(cfg: p, backdrop: backdrop).frame(width: w, height: h) }
            ModWebView(mod: mod, instance: inst,
                       origin: CGPoint(x: cx - bw / 2 - m, y: cy - bh / 2 - m),
                       screenSize: size,
                       rotation: rot, margin: m, stageSize: CGSize(width: bw, height: bh))
                .frame(width: bw + 2 * m, height: bh + 2 * m)
                .clipShape(RoundedRectangle(cornerRadius: m > 0 ? 0 : CGFloat(panel?.corner ?? 0), style: .continuous))
        }
        .frame(width: w, height: h)
        .opacity(inst.opacity)
        .position(x: cx, y: cy)
    }
}

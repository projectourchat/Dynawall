// Dynawall · by Neoblizz7x
import Foundation

extension ModLibrary {
    /// Writes the bundled sample mods into the Mods folder (refreshed on each launch).
    func installBuiltins() {
        let fm = FileManager.default
        for (id, files) in BuiltinMods.all {
            let dir = modsDir.appendingPathComponent(id, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for (name, text) in files {
                try? text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
        }
        reload()
    }
}

enum BuiltinMods {
    static let all: [String: [String: String]] = [
        "vw.neon-hud-clock": ["manifest.json": hudManifest, "index.html": hudHTML],
        "vw.particle-field": ["manifest.json": particleManifest, "index.html": particleHTML],
        "vw.audio-visualizer": ["manifest.json": audioManifest, "index.html": audioHTML],
        "vw.player-card": ["manifest.json": playerManifest, "index.html": playerHTML],
        "vw.lyrics-view": ["manifest.json": lyricsManifest, "index.html": lyricsHTML]
    ]

    static let playerManifest = #"""
    {
      "id": "vw.player-card", "name": "Player Card", "author": "Neoblizz7x",
      "version": "1.1", "description": "Now-playing card for Apple Music, Spotify and YouTube: cover art, title, artist, the current lyric line and a live timeline. Reference mod for vw.media and vw.lyric.",
      "width": 460, "height": 190,
      "permissions": [],
      "options": [
        {"id": "artColor", "label": "Accent from artwork", "type": "bool", "default": true},
        {"id": "accent", "label": "Accent color", "type": "color", "default": "#FFFFFF"},
        {"id": "backdrop", "label": "Blurred artwork backdrop", "type": "bool", "default": true},
        {"id": "showTime", "label": "Show timeline", "type": "bool", "default": true},
        {"id": "showLyrics", "label": "Show lyrics", "type": "bool", "default": true},
        {"id": "hideIdle", "label": "Hide when nothing plays", "type": "bool", "default": true},
        {"id": "font", "label": "Font", "type": "font", "default": ""}
      ]
    }
    """#

    static let playerHTML = #"""
    <!doctype html><meta charset="utf-8">
    <style>
    html,body{margin:0;height:100%;overflow:hidden;background:transparent;font-family:-apple-system,"SF Pro Display",sans-serif;color:#fff}
    #card{position:absolute;inset:6px;display:flex;gap:16px;align-items:center;padding:14px;border-radius:22px;
          background:rgba(18,18,22,.38);overflow:hidden;isolation:isolate;transition:opacity .5s}
    #card.idle{opacity:0}
    #bg{position:absolute;inset:-40px;z-index:-1;background-size:cover;background-position:center;filter:blur(28px) saturate(1.5);opacity:.6;transition:opacity .5s}
    #art{flex:none;height:100%;aspect-ratio:1;border-radius:14px;background:rgba(255,255,255,.12) center/cover no-repeat;box-shadow:0 6px 20px rgba(0,0,0,.35)}
    #info{flex:1;min-width:0;display:flex;flex-direction:column;justify-content:center;gap:4px}
    #src{font-size:11px;letter-spacing:.14em;text-transform:uppercase;opacity:.65}
    #title{font-size:20px;font-weight:650;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    #artist{font-size:14px;opacity:.8;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-height:1.2em}
    #lyric{font-size:13px;font-style:italic;opacity:.92;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-height:1.3em;transition:opacity .3s}
    #lyric:empty{opacity:0}
    #tl{margin-top:8px}
    #bar{height:4px;border-radius:2px;background:rgba(255,255,255,.22);overflow:hidden}
    #fill{height:100%;width:100%;background:var(--a,#fff);transform-origin:left center;transform:scaleX(0)}
    #times{display:flex;justify-content:space-between;font-size:11px;opacity:.7;margin-top:5px;font-variant-numeric:tabular-nums}
    </style>
    <div id="card" class="idle">
      <div id="bg"></div><div id="art"></div>
      <div id="info">
        <div id="src"></div><div id="title"></div><div id="artist"></div><div id="lyric"></div>
        <div id="tl"><div id="bar"><div id="fill"></div></div><div id="times"><span id="t1"></span><span id="t2"></span></div></div>
      </div>
    </div>
    <script>
    const $ = id => document.getElementById(id);
    let lastArt = null, s1 = '', s2 = '';
    const fmt = s => { s = Math.max(0, Math.floor(s || 0)); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); };
    function setText(id, v) { const e = $(id); if (e.textContent !== v) e.textContent = v; }

    function render() {
      const m = vw.media, o = vw.options;
      $('card').classList.toggle('idle', !m && o.hideIdle !== false);
      document.body.style.fontFamily = o.font ? '"' + o.font + '",-apple-system,sans-serif' : '';
      $('bg').style.display = o.backdrop === false ? 'none' : '';
      if (!m) { setText('title', 'Nothing playing'); setText('artist', ''); setText('src', ''); setArt(null); return; }
      setText('src', m.source + (m.isAd ? ' · ad' : m.playing ? '' : ' · paused'));
      setText('title', m.title);
      setText('artist', [m.artist, m.album].filter(Boolean).join(' · '));
      setArt(m.artwork);
      const a = (o.artColor !== false && m.color) ? m.color : (o.accent || '#FFFFFF');
      document.documentElement.style.setProperty('--a', a);
      $('tl').style.display = o.showTime === false ? 'none' : '';
    }
    function setArt(u) {
      if (u === lastArt) return; lastArt = u;
      const v = u ? 'url(' + u + ')' : 'none';
      $('art').style.backgroundImage = v; $('bg').style.backgroundImage = v;
    }
    vw.onMedia(render); vw.onOptionChanged(render); render();

    let lyText = '';
    function lyrics() {
      const e = $('lyric');
      if (vw.options.showLyrics === false) { e.style.display = 'none'; return; }
      e.style.display = '';
      const l = vw.lyric;
      const t = l && l.synced ? l.text : '';
      if (t !== lyText) { lyText = t; e.textContent = t ? '\u266A ' + t : ''; }
    }

    function frame() {
      requestAnimationFrame(frame);
      if (vw.paused) return;
      lyrics();
      const m = vw.media;
      if (!m || vw.options.showTime === false) return;
      const has = m.duration > 0;
      $('fill').style.transform = 'scaleX(' + (has ? Math.min(1, m.progress) : 1) + ')';
      const a = fmt(m.position), b = has ? fmt(m.duration) : 'LIVE';
      if (a !== s1) { s1 = a; $('t1').textContent = a; }
      if (b !== s2) { s2 = b; $('t2').textContent = b; }
    }
    frame();
    </script>
    """#

    static let lyricsManifest = #"""
    {
      "id": "vw.lyrics-view", "name": "Lyrics", "author": "Neoblizz7x",
      "version": "1.0", "description": "Big line-by-line lyrics of the song that is playing (Apple Music, Spotify, YouTube). Reference mod for vw.lyric.",
      "width": 900, "height": 260,
      "permissions": [],
      "options": [
        {"id": "accent", "label": "Highlight color", "type": "color", "default": "#FFFFFF"},
        {"id": "artColor", "label": "Highlight from artwork", "type": "bool", "default": true},
        {"id": "adjacent", "label": "Show previous / next line", "type": "bool", "default": true},
        {"id": "size", "label": "Text size", "type": "number", "default": 44, "min": 20, "max": 90},
        {"id": "font", "label": "Font", "type": "font", "default": ""}
      ]
    }
    """#

    static let lyricsHTML = #"""
    <!doctype html><meta charset="utf-8">
    <style>
    html,body{margin:0;height:100%;overflow:hidden;background:transparent;font-family:-apple-system,"SF Pro Display",sans-serif;color:#fff}
    #w{position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;text-align:center;padding:0 5%;gap:.35em;text-shadow:0 2px 14px rgba(0,0,0,.55)}
    .l{max-width:100%;line-height:1.15;transition:opacity .35s,transform .35s}
    #cur{font-weight:750;color:var(--a,#fff)}
    #prev,#next{font-size:.55em;opacity:.45;font-weight:600}
    </style>
    <div id="w"><div class="l" id="prev"></div><div class="l" id="cur"></div><div class="l" id="next"></div></div>
    <script>
    const $ = id => document.getElementById(id);
    let key = '';
    function style() {
      const o = vw.options, m = vw.media;
      const a = (o.artColor !== false && m && m.color) ? m.color : (o.accent || '#FFFFFF');
      document.documentElement.style.setProperty('--a', a);
      $('w').style.fontSize = (o.size || 44) + 'px';
      $('w').style.fontFamily = o.font ? '"' + o.font + '",-apple-system,sans-serif' : '';
      const adj = o.adjacent === false ? 'none' : '';
      $('prev').style.display = adj; $('next').style.display = adj;
    }
    function frame() {
      requestAnimationFrame(frame);
      if (vw.paused) return;
      const l = vw.lyric, m = vw.media;
      let prev = '', cur = '', next = '';
      if (!m) cur = '';
      else if (!vw.lyrics) cur = '';
      else if (vw.lyrics.instrumental) cur = '\u266A  Instrumental  \u266A';
      else if (l && l.synced) { prev = l.prev; cur = l.text || '\u266A'; next = l.next; }
      const k = prev + '|' + cur + '|' + next;
      if (k !== key) { key = k; $('prev').textContent = prev; $('cur').textContent = cur; $('next').textContent = next; }
    }
    vw.onOptionChanged(style); vw.onMedia(style); style(); frame();
    </script>
    """#

    static let hudManifest = #"""
    {
      "id": "vw.neon-hud-clock", "name": "Neon HUD Clock", "author": "Neoblizz7x",
      "version": "1.0", "description": "Glowing clock with CPU and memory rings.",
      "width": 460, "height": 460,
      "options": [
        {"id": "accent", "label": "Accent color", "type": "color", "default": "#00E5FF"},
        {"id": "seconds", "label": "Show seconds", "type": "bool", "default": true},
        {"id": "font", "label": "Font", "type": "font", "default": ""}
      ]
    }
    """#

    static let hudHTML = #"""
    <!doctype html><meta charset="utf-8">
    <style>
    html,body{margin:0;height:100%;overflow:hidden;background:transparent;font-family:-apple-system,"SF Pro Display",sans-serif}
    canvas{position:absolute;inset:0;width:100%;height:100%}
    #t{position:absolute;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;
       color:var(--a);text-shadow:0 0 10px var(--a),0 0 30px var(--a)}
    #time{font-weight:200;font-size:17vmin;letter-spacing:.04em}
    #date{font-size:4vmin;opacity:.8;letter-spacing:.3em;text-transform:uppercase;margin-top:1vmin}
    </style>
    <canvas id="c"></canvas><div id="t"><div id="time"></div><div id="date"></div></div>
    <script>
    const c=document.getElementById('c'),x=c.getContext('2d');
    function size(){const d=devicePixelRatio||1;c.width=innerWidth*d;c.height=innerHeight*d;x.setTransform(d,0,0,d,0,0)}
    addEventListener('resize',size);size();
    function ring(cx,cy,r,frac,w,col,alpha){
      x.lineWidth=w;x.globalAlpha=.18;x.strokeStyle=col;x.beginPath();x.arc(cx,cy,r,0,Math.PI*2);x.stroke();
      x.globalAlpha=alpha;x.beginPath();x.arc(cx,cy,r,-Math.PI/2,-Math.PI/2+Math.PI*2*Math.max(0.005,Math.min(1,frac)));x.stroke();
    }
    function frame(){
      requestAnimationFrame(frame);
      if(vw.paused)return;
      const o=vw.options,a=o.accent||'#00E5FF',n=new Date(),w=innerWidth,h=innerHeight,m=Math.min(w,h);
      document.documentElement.style.setProperty('--a',a);
      document.getElementById('t').style.fontFamily=o.font?'"'+o.font+'",-apple-system,sans-serif':'';
      x.clearRect(0,0,w,h);x.lineCap='round';x.shadowColor=a;x.shadowBlur=14;
      ring(w/2,h/2,m*.46,(n.getSeconds()+n.getMilliseconds()/1000)/60,3,a,1);
      ring(w/2,h/2,m*.41,vw.system.cpu/100,6,a,.9);
      ring(w/2,h/2,m*.36,vw.system.memory/100,3,a,.6);
      let t=String(n.getHours()).padStart(2,'0')+':'+String(n.getMinutes()).padStart(2,'0');
      if(o.seconds)t+=':'+String(n.getSeconds()).padStart(2,'0');
      document.getElementById('time').textContent=t;
      document.getElementById('date').textContent=n.toLocaleDateString(undefined,{weekday:'short',month:'short',day:'numeric'});
    }
    frame();
    </script>
    """#

    static let particleManifest = #"""
    {
      "id": "vw.particle-field", "name": "Particle Field", "author": "Neoblizz7x",
      "version": "1.0", "description": "Drifting connected particles.",
      "width": 900, "height": 600,
      "options": [
        {"id": "color", "label": "Color", "type": "color", "default": "#7CFFCB"},
        {"id": "count", "label": "Particles", "type": "number", "default": 70, "min": 10, "max": 250},
        {"id": "speed", "label": "Speed", "type": "number", "default": 1, "min": 0.1, "max": 4}
      ]
    }
    """#

    static let particleHTML = #"""
    <!doctype html><meta charset="utf-8">
    <style>html,body{margin:0;height:100%;overflow:hidden;background:transparent}canvas{width:100%;height:100%}</style>
    <canvas id="c"></canvas>
    <script>
    const c=document.getElementById('c'),x=c.getContext('2d');
    let P=[];
    function size(){const d=devicePixelRatio||1;c.width=innerWidth*d;c.height=innerHeight*d;x.setTransform(d,0,0,d,0,0)}
    function init(){P=Array.from({length:Math.floor(vw.options.count||70)},()=>({
      x:Math.random()*innerWidth,y:Math.random()*innerHeight,vx:Math.random()-.5,vy:Math.random()-.5}))}
    addEventListener('resize',size);vw.onOptionChanged(init);size();init();
    function frame(){
      requestAnimationFrame(frame);
      if(vw.paused)return;
      const o=vw.options,col=o.color||'#7CFFCB',s=o.speed||1,w=innerWidth,h=innerHeight;
      x.clearRect(0,0,w,h);x.fillStyle=col;x.strokeStyle=col;
      for(const p of P){
        p.x+=p.vx*s;p.y+=p.vy*s;
        if(p.x<0||p.x>w)p.vx*=-1;if(p.y<0||p.y>h)p.vy*=-1;
        x.globalAlpha=1;x.beginPath();x.arc(p.x,p.y,2,0,6.283);x.fill();
      }
      for(let i=0;i<P.length;i++)for(let j=i+1;j<P.length;j++){
        const dx=P[i].x-P[j].x,dy=P[i].y-P[j].y,d=Math.hypot(dx,dy);
        if(d<120){x.globalAlpha=(1-d/120)*.5;x.beginPath();x.moveTo(P[i].x,P[i].y);x.lineTo(P[j].x,P[j].y);x.stroke();}
      }
    }
    frame();
    </script>
    """#

    static let audioManifest = #"""
    {
      "id": "vw.audio-visualizer", "name": "Audio Visualizer (WebGL)", "author": "Neoblizz7x",
      "version": "1.0", "description": "Full-screen WebGL visualizer driven by live audio. Choose the source in Settings > Audio.",
      "width": 1920, "height": 1080, "fill": true,
      "options": [
        {"id": "colorA", "label": "Color A", "type": "color", "default": "#00E5FF"},
        {"id": "colorB", "label": "Color B", "type": "color", "default": "#B14BFF"},
        {"id": "sensitivity", "label": "Sensitivity", "type": "number", "default": 1, "min": 0.2, "max": 3},
        {"id": "bars", "label": "Bars instead of radial", "type": "bool", "default": false},
        {"id": "overlay", "label": "See video through dark areas", "type": "bool", "default": false},
        {"id": "quality", "label": "Render quality", "type": "number", "default": 0.6, "min": 0.3, "max": 1}
      ]
    }
    """#

    static let audioHTML = #"""
    <!doctype html><meta charset="utf-8">
    <style>html,body{margin:0;height:100%;overflow:hidden;background:transparent}canvas{position:absolute;inset:0;width:100%;height:100%}</style>
    <canvas id="c"></canvas>
    <script>
    const c = document.getElementById('c');
    const gl = c.getContext('webgl', {alpha: true, premultipliedAlpha: true, antialias: false});
    const VS = 'attribute vec2 p;void main(){gl_Position=vec4(p,0.,1.);}';
    const FS = `
    precision highp float;
    uniform vec2 uRes;
    uniform float uTime, uBass, uMid, uTre, uLev, uBars, uOverlay;
    uniform vec3 uA, uB;
    uniform sampler2D uBands;
    float band(float x){ return texture2D(uBands, vec2(clamp(x,0.0,1.0), 0.5)).r; }
    float hash(vec2 p){ return fract(sin(dot(p, vec2(127.1,311.7))) * 43758.5453); }
    float noise(vec2 p){
      vec2 i = floor(p), f = fract(p); f = f*f*(3.0-2.0*f);
      return mix(mix(hash(i), hash(i+vec2(1.0,0.0)), f.x), mix(hash(i+vec2(0.0,1.0)), hash(i+vec2(1.0,1.0)), f.x), f.y);
    }
    float fbm(vec2 p){ float v=0.0, a=0.5; for(int i=0;i<4;i++){ v+=a*noise(p); p*=2.03; a*=0.5; } return v; }
    void main(){
      float m = min(uRes.x, uRes.y);
      vec2 uv = (gl_FragCoord.xy - 0.5*uRes) / m;
      float r = length(uv);
      float n = fbm(uv*1.8 + vec2(uTime*0.04, -uTime*0.03) + uBass*0.5);
      vec3 col = mix(uB*0.10, uA*0.45, n) * (0.35 + uLev*1.4 + uBass*0.6);
      if (uBars < 0.5) {
        float ang = abs(atan(uv.y, uv.x)) / 3.14159265;
        float b = band(ang);
        float base = 0.20 + uBass*0.05;
        float edge = base + b*0.30;
        float ring = smoothstep(0.008, 0.0, abs(r-base));
        float spike = step(base, r) * step(r, edge) * (0.6 + 0.4*(r-base)/max(edge-base,0.001));
        col += uA*ring*(0.7+uBass*1.8);
        col += mix(uA, uB, b) * spike * (0.5 + b);
        col += uB * 0.012 / max(abs(r-base), 0.01) * (0.3 + uTre);
      } else {
        vec2 s = gl_FragCoord.xy / uRes;
        float nb = 56.0;
        float idx = floor(s.x*nb);
        float bx = fract(s.x*nb);
        float v = band((idx+0.5)/nb);
        float h = 0.03 + v*0.6;
        float bar = step(s.y, h) * smoothstep(0.0,0.12,bx) * smoothstep(1.0,0.88,bx);
        col += mix(uA, uB, s.y/max(h,0.02)) * bar * 0.95;
        col += uA * 0.05 * smoothstep(h+0.06, h, s.y) * step(h, s.y) * v;
      }
      col = col / (1.0 + col*0.35);
      float al = max(col.r, max(col.g, col.b));
      gl_FragColor = mix(vec4(col, 1.0), vec4(col, al), uOverlay);
    }`;
    function sh(t, src){ const s = gl.createShader(t); gl.shaderSource(s, src); gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) console.error(gl.getShaderInfoLog(s)); return s; }
    const pr = gl.createProgram();
    gl.attachShader(pr, sh(gl.VERTEX_SHADER, VS)); gl.attachShader(pr, sh(gl.FRAGMENT_SHADER, FS));
    gl.linkProgram(pr); gl.useProgram(pr);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1,-1, 1,-1, -1,1, 1,1]), gl.STATIC_DRAW);
    const loc = gl.getAttribLocation(pr, 'p'); gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
    const U = n => gl.getUniformLocation(pr, n);
    const tex = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, tex);
    for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR],
                          [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    gl.uniform1i(U('uBands'), 0);
    gl.clearColor(0, 0, 0, 0);

    const rgb = h => { h = h || '#ffffff'; return [parseInt(h.slice(1,3),16)/255, parseInt(h.slice(3,5),16)/255, parseInt(h.slice(5,7),16)/255]; };
    function resize() {
      const q = (vw.options.quality || 0.6) * Math.min(devicePixelRatio || 1, 2);
      c.width = Math.max(2, Math.floor(innerWidth * q)); c.height = Math.max(2, Math.floor(innerHeight * q));
      gl.viewport(0, 0, c.width, c.height);
    }
    addEventListener('resize', resize); vw.onOptionChanged(resize); resize();

    const cur = new Float32Array(64), data = new Uint8Array(64);
    let bass = 0, mid = 0, tre = 0, lev = 0;
    const ease = (v, t) => v + (t - v) * (t > v ? 0.5 : 0.12);
    function frame(ms) {
      requestAnimationFrame(frame);
      if (vw.paused) return;
      const o = vw.options, a = vw.audio, k = o.sensitivity || 1;
      for (let i = 0; i < 64; i++) {
        const t = a ? Math.min(1, a.bands[i] * k) : 0;
        cur[i] = ease(cur[i], t); data[i] = Math.round(cur[i] * 255);
      }
      bass = ease(bass, a ? Math.min(1, a.bass * k) : 0); mid = ease(mid, a ? Math.min(1, a.mid * k) : 0);
      tre = ease(tre, a ? Math.min(1, a.treble * k) : 0); lev = ease(lev, a ? Math.min(1, a.level * k) : 0);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, 64, 1, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, data);
      gl.uniform2f(U('uRes'), c.width, c.height); gl.uniform1f(U('uTime'), ms / 1000);
      gl.uniform1f(U('uBass'), bass); gl.uniform1f(U('uMid'), mid); gl.uniform1f(U('uTre'), tre); gl.uniform1f(U('uLev'), lev);
      gl.uniform1f(U('uBars'), o.bars ? 1 : 0); gl.uniform1f(U('uOverlay'), o.overlay ? 1 : 0);
      gl.uniform3fv(U('uA'), rgb(o.colorA)); gl.uniform3fv(U('uB'), rgb(o.colorB));
      gl.clear(gl.COLOR_BUFFER_BIT); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }
    requestAnimationFrame(frame);
    </script>
    """#
}

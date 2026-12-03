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
        "vw.particle-field": ["manifest.json": particleManifest, "index.html": particleHTML]
    ]

    static let hudManifest = #"""
    {
      "id": "vw.neon-hud-clock", "name": "Neon HUD Clock", "author": "VideoWallpaper",
      "version": "1.0", "description": "Glowing clock with CPU and memory rings.",
      "width": 460, "height": 460,
      "options": [
        {"id": "accent", "label": "Accent color", "type": "color", "default": "#00E5FF"},
        {"id": "seconds", "label": "Show seconds", "type": "bool", "default": true}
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
      "id": "vw.particle-field", "name": "Particle Field", "author": "VideoWallpaper",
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
}

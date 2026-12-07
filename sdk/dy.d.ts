// Dynawall mod API v5 — typings for editor autocomplete.
// API 4: Deep Glow. API 5: advanced glass materials, dy.materials, glassRenderer.
// Put this next to main.js and add:   // @ts-check   and   /// <reference path="dy.d.ts" />

type DyGlowPreset = "soft" | "neon" | "cinematic" | "streak" | "dreamy";
/** Deep Glow: an HDR optical bloom made from the node's own bright parts (needs api 4). */
interface DyGlow {
  /** start from a preset, then override single values */
  preset?: DyGlowPreset;
  /** linear-light luminance above which things glow, 0…1.5 (default 0.35) */ threshold?: number;
  /** softness of the threshold edge, 0…1 (default 0.5) */ knee?: number;
  /** exposure, 0…8; 0 = off (default 1) */ intensity?: number;
  /** reach of the halo in points, 2…200 (default 24). Points, so 1x and 2x screens look the same */ radius?: number;
  /** 0.5 = physical inverse-square; lower = hazier, higher = tighter (default 0.5) */ falloff?: number;
  /** -1…1: > 0 stretches the halo into a horizontal streak, < 0 vertical (default 0) */ anamorphic?: number;
  /** 0…1 chromatic aberration (red / blue fringes) in the halo (default 0) */ chroma?: number;
  /** 0…1 lens dirt that only lights up near bright parts (default 0) */ dirt?: number;
  /** multiplies the halo colour (default white = the content's own colour) */ tint?: string;
  tone?: "aces" | "reinhard";
  /** "add" = soft additive (default), "screen" */ blend?: "add" | "screen";
}

type DyGlassStyle = "frosted" | "bright" | "liquid" | "crystal" | "water" | "prismatic" | "smoked" | "iridescent";
type DyGlassRenderer = "inherit" | "system" | "liquid" | "none";

/** Shared glass look (both system and Liquid Engine backends). */
interface DyGlassConfig {
  style?: DyGlassStyle | "off";
  blur?: number;
  tint?: string;
  tintOpacity?: number;
  corner?: number;
  border?: number;
  padding?: number;
  highlight?: number;
  glow?: number;
  panel?: boolean;
}

/** API 5 material description (Liquid Engine optics; system backend maps to closest look). */
interface DyMaterialOptics {
  ior?: number;
  refraction?: number;
  dispersion?: number;
  fresnel?: number;
  thickness?: number;
}
interface DyMaterialSurface {
  roughness?: number;
  distortion?: number;
  radius?: number;
}
interface DyMaterialLighting {
  enabled?: boolean;
  specular?: number;
  caustics?: boolean;
  edgeLight?: number;
}
interface DyMaterialAnimation {
  enabled?: boolean;
  speed?: number;
  fluidIntensity?: number;
}
interface DyMaterial {
  type?: "liquidGlass" | "glass";
  preset?: DyGlassStyle;
  optics?: DyMaterialOptics;
  surface?: DyMaterialSurface;
  lighting?: DyMaterialLighting;
  animation?: DyMaterialAnimation;
}

/** Convenience overrides accepted by dy.materials.create() */
interface DyMaterialCreateOptions extends DyMaterial {
  preset?: DyGlassStyle;
  ior?: number;
  refraction?: number;
  dispersion?: number;
  fresnel?: number;
  thickness?: number;
  roughness?: number;
  radius?: number;
  fluidIntensity?: number;
  speed?: number;
  caustics?: boolean;
}

interface DyMaterials {
  /** Known preset names */
  presets(): DyGlassStyle[];
  /** Build a material description object */
  create(opts?: DyMaterialCreateOptions): DyMaterial;
  /** Wrap children in a { type: "material", material, children } node */
  container(opts: DyMaterialCreateOptions | undefined, children?: DyNode | DyNode[]): DyNode;
}

type DyColor = string; // "#RRGGBB", "#RRGGBBAA", "#RGB" or white/black/clear/red/green/blue/yellow/orange/pink/purple/gray

interface DyStyle {
  w?: number; h?: number; fillW?: boolean; fillH?: boolean;
  pad?: number; padX?: number; padY?: number;
  bg?: DyColor; radius?: number;
  /** system / liquid glass panel behind the node. true = user mod setting; style name; or API 5 material object */
  glass?: boolean | DyGlassStyle | DyGlassConfig | DyMaterial;
  /** API 5: backend preference for this node/mod when supported */
  glassRenderer?: DyGlassRenderer;
  /** Deep Glow around this node. true = the glow look the user / manifest chose for this mod; a preset name or an object is your own look. At most 4 glowing nodes per mod. */
  glow?: boolean | DyGlowPreset | DyGlow;
  opacity?: number; rotate?: number; scale?: number; x?: number; y?: number; blur?: number;
  shadow?: DyColor; shadowBlur?: number;
}
interface DyStack extends DyStyle { type: "stack" | "hstack" | "vstack" | "zstack"; dir?: "h" | "v" | "z"; spacing?: number; align?: string; children?: DyNode[] }
interface DyText extends DyStyle {
  type: "text"; text: string; size?: number; color?: DyColor;
  weight?: "ultralight" | "thin" | "light" | "regular" | "medium" | "semibold" | "bold" | "heavy" | "black";
  design?: "default" | "rounded" | "serif" | "mono"; font?: string; digits?: boolean;
  textAlign?: "leading" | "center" | "trailing"; lines?: number; minScale?: number; tracking?: number;
  /** letters filled with system frosted glass (same pipeline as Dynawall's own widgets); `color` is ignored. true = follow the user's glass setting */
  glassText?: boolean | "frosted" | "bright" | "liquid";
}
interface DyImage extends DyStyle { type: "image"; /** "@artwork"-style value from dy.media.artwork, or a file in the mod folder */ src?: string; fit?: "fill" | "fit"; tint?: DyColor; placeholder?: DyColor }
interface DyShape extends DyStyle { type: "shape"; shape?: "rect" | "circle" | "ellipse" | "capsule"; fill?: DyColor; gradient?: DyColor[]; angle?: number; stroke?: DyColor; lineWidth?: number }
interface DyBars extends DyStyle { type: "bars"; values: number[]; color?: DyColor; gap?: number; radius?: number; minHeight?: number; mode?: "bottom" | "center" }
interface DyProgress extends DyStyle { type: "progress"; value: number; color?: DyColor; track?: DyColor; thickness?: number; style?: "line" | "wave"; amplitude?: number; wavelength?: number; phase?: number }
type DyOp =
  | { op: "rect"; x: number; y: number; w: number; h: number; r?: number; fill?: DyColor; stroke?: DyColor; lw?: number; a?: number }
  | { op: "circle"; x: number; y: number; r?: number; fill?: DyColor; stroke?: DyColor; lw?: number; a?: number }
  | { op: "line"; x1: number; y1: number; x2: number; y2: number; stroke?: DyColor; lw?: number; a?: number }
  | { op: "poly"; points: number[][]; closed?: boolean; fill?: DyColor; stroke?: DyColor; lw?: number; a?: number }
  | { op: "text"; x: number; y: number; text: string; size?: number; color?: DyColor; weight?: string; align?: "leading" | "center" | "trailing"; a?: number };
interface DyCanvas extends DyStyle { type: "canvas"; /** "px" (default) or "norm" (0…1 of the node's size) */ unit?: "px" | "norm"; ops: DyOp[] }
interface DySpacer extends DyStyle { type: "spacer" }
interface DyGraphSeries { values: number[]; color?: DyColor; style?: "line" | "area" | "step" | "bars"; lineWidth?: number }
/** A realtime graph. Give it `values` (one line) or `series` (up to 8 lines). Give it a w and h. */
interface DyGraph extends DyStyle {
  type: "graph";
  values?: number[]; series?: DyGraphSeries[];
  style?: "line" | "area" | "step" | "bars"; color?: DyColor; lineWidth?: number;
  /** fixed value range; without them the range follows the data (starting at 0 for positive data) */ min?: number; max?: number;
  /** 0…1: slides the graph left between two samples so it moves smoothly. Use dy.systemPhase or series.phase() */ phase?: number;
  /** number of horizontal guide lines (0…12) */ grid?: number; gridColor?: DyColor;
  smooth?: boolean; /** mark the newest value */ dot?: boolean; /** area fill strength 0…1 (default 0.4) */ fillOpacity?: number;
}
/** A circular gauge: a 270° arc, or a full ring. */
interface DyGauge extends DyStyle { type: "gauge"; value: number; style?: "arc" | "ring"; color?: DyColor; track?: DyColor; thickness?: number }
type DyNode = DyStack | DyText | DyImage | DyShape | DyBars | DyProgress | DyCanvas | DyGraph | DyGauge | DySpacer;

interface DyMedia {
  source: string; app: string; kind: "audio" | "video"; title: string; artist: string; album: string;
  playing: boolean; isAd: boolean; position: number; duration: number; progress: number; rate: number; live: boolean; estimated: boolean;
  trackID: string; url: string; canControl: boolean; canSeek: boolean;
  /** use as an image src; undefined while the cover is loading */ artwork?: string; /** dominant colour of the cover */ color?: string;
}
interface DyLyricLine { t: number; text: string }
interface DyLyrics { trackID: string; synced: boolean; instrumental: boolean; lines: DyLyricLine[]; plain: string; source: string; duration: number; offset: number }
interface DyLyric { synced: boolean; index: number; text: string; prev: string; next: string; start: number; end: number; progress: number }
interface DyAudio { /** 64 bands, 0…1 */ bands: number[]; level: number; bass: number; mid: number; treble: number }
interface DySystem {
  cpu?: number; memory?: number; battery?: number; charging?: boolean; trashItems?: number; trashBytes?: number;
  /** the last 120 seconds, oldest first, one value per second; already full when the mod starts */
  history?: { cpu: number[]; memory: number[]; battery?: number[] };
}
/** A rolling buffer of numbers for realtime graphs. */
interface DySeries {
  readonly name: string; readonly size: number;
  push(value: number): DySeries;
  /** the values pushed so far (at most `size`) */ values(): number[];
  /** always `size` values; slots that have no sample yet repeat the oldest value */ padded(): number[];
  last(): number; min(): number; max(): number; avg(): number; clear(): DySeries;
  /** 0…1: how far we are into the current sample interval; give it to a graph's `phase` */ phase(): number;
  /** fill from saved values */ seed(values: number[], at?: number): DySeries;
}
interface DySeriesFactory {
  (name: string, opts?: { size?: number; interval?: number }): DySeries;
  has(name: string): boolean; drop(name: string): void;
  /** calls fn every `ms` (default 1000) and pushes what it returns */ sample(name: string, fn: () => number | null | undefined, ms?: number, opts?: { size?: number }): DySeries;
}
interface DyApp {
  /** bundle id, e.g. "com.hnc.Discord" */ id: string; name: string;
  installed: boolean; running: boolean; /** in front right now */ active: boolean; hidden: boolean;
  /** what the Dock shows on the icon ("3", "•"), or null. Needs Accessibility (dy.apps.badgeAccess) */ badge: string | null;
  /** the badge as a number: 0 = none, 1 for a dot */ unread: number;
  /** use as an image src; works for apps that are not running too */ icon: string;
  /** the track, when this app is what dy.media comes from (Spotify, Music, a browser tab) */ nowPlaying: DyMedia | null;
  /** extra facts from a native AppDetailProvider, if one exists for this app */ details: Record<string, any> | null;
  /** false when Dynawall has no entry for it (then only id, name, icon and installed:false are meaningful) */ known: boolean;
}
interface DyApps {
  /** one app by bundle id, name or short name ("discord", "whatsapp", "spotify"…). Never null. */ get(query: string): DyApp;
  /** running apps plus the well-known installed ones */ list(): DyApp[]; running(): DyApp[];
  /** the app in front, or null */ readonly active: DyApp | null;
  /** true when macOS Accessibility is allowed (needed for badges) */ readonly badgeAccess: boolean;
  /** the short names get() understands */ known(): Record<string, string>;
  onChange(fn: (apps: DyApp[]) => void): DyUnsub;
  /** needs "apps.control" */ open(query: string): boolean;
  /** needs "apps.control" */ hide(query: string): boolean;
}
interface DyHttpResponse { ok: boolean; status: number; text: string; json(): any }
type DyEvent = "ready" | "tick" | "media" | "track" | "play" | "pause" | "seek" | "lyrics" | "lyricsState" | "line" | "options" | "paused" | "system" | "apps";
type DyUnsub = () => void;

interface Dy {
  readonly /** 5 = materials / advanced glass; 4 = glow */
  apiVersion: number;
  readonly modID: string;
  readonly permissions: string[];
  /** manifest option values (defaults applied) */ options: Record<string, any>;
  size: { width: number; height: number };
  media: DyMedia | null;
  lyrics: DyLyrics | null;
  lyricsState: "off" | "idle" | "searching" | "found" | "plain" | "instrumental" | "none" | "ad";
  lyricPlaceholder: string;
  lyric: DyLyric | null;
  /** needs "audio" in permissions */ audio: DyAudio | null;
  /** needs "systemMetrics" in permissions */ system: DySystem;
  time: Date;
  /** 0…1 progress to the next system sample (once per second); give it to a graph's `phase` */ readonly systemPhase: number;
  /** needs "apps": installed / running apps, icons, Dock badges */ apps: DyApps;
  /** rolling number buffers for realtime graphs */ series: DySeriesFactory;
  paused: boolean;
  vars: Record<string, any>;
  /** return the scene to draw; called every tick and after every change */ render?: (dy: Dy) => DyNode | null | undefined;
  on(event: DyEvent, fn: (data: any) => void): DyUnsub;
  once(event: DyEvent, fn: (data: any) => void): DyUnsub;
  off(event: DyEvent, fn: (data: any) => void): void;
  emit(event: string, data?: any): void;
  /** change what THIS mod sees: "media" | "position" | "lyric" | "lyrics" */
  filter(name: "media" | "position" | "lyric" | "lyrics", fn: (value: any, media: DyMedia | null) => any): DyUnsub;
  set(key: string, value: any): void;
  requestRender(): void;
  /** API 5: liquid-glass material helpers (no raw GPU access) */
  materials: DyMaterials;
  storage: { get<T = any>(key: string, fallback?: T): T; set(key: string, value: any): void; remove(key: string): void; all(): Record<string, any>; clear(): void };
  /** needs "network" */ http: { get(url: string, opts?: { headers?: Record<string, string> }): Promise<DyHttpResponse>; post(url: string, body: any, opts?: { headers?: Record<string, string> }): Promise<DyHttpResponse>; request(method: string, url: string, opts?: { headers?: Record<string, string>; body?: any }): Promise<DyHttpResponse> };
  /** needs "media.control" */ player: { toggle(): boolean; play(): boolean; pause(): boolean; next(): boolean; previous(): boolean; seek(seconds: number): boolean };
  /** needs "bus" */ bus: { publish(topic: string, data: any): boolean; subscribe(topic: string, fn: (data: any, info: { topic: string; from: string }) => void): DyUnsub };
  ports: {
    media: { get(): DyMedia | null; onChange(fn: (m: DyMedia | null) => void): DyUnsub; setLocalOffset(seconds: number): void; override(fields: Partial<DyMedia> | null): void; player: Dy["player"] };
    lyrics: {
      get(): DyLyrics | null; current(): DyLyric | null; getOffset(): number; readonly state: string;
      lineAt(seconds: number): { index: number; t: number; text: string };
      parseLRC(text: string): DyLyricLine[];
      onChange(fn: (l: DyLyrics | null) => void): DyUnsub; onLine(fn: (l: DyLyric | null) => void): DyUnsub;
      /** with "lyrics.write" every mod and Settings see it; otherwise only this mod */
      provide(lyrics: string | DyLyricLine[] | Partial<DyLyrics>, opts?: { source?: string }): void;
      setOffset(seconds: number): void; clear(): void; retry(): void;
      /** asked when Dynawall found nothing; return LRC text, lines, or null */
      registerProvider(name: string, fn: (media: DyMedia) => Promise<string | DyLyricLine[] | null> | string | DyLyricLine[] | null): void;
    };
    bus: Dy["bus"];
  };
  // helpers, also available inside "=expressions" in scene.json
  fmt(date: Date | null, pattern?: string): string;
  fmtTime(seconds: number): string;
  pad2(n: number): string;
  clamp(v: number, min: number, max: number): number;
  lerp(a: number, b: number, t: number): number;
  map(v: number, inMin: number, inMax: number, outMin: number, outMax: number): number;
  rgba(r: number, g: number, b: number, a?: number): string;
  hsl(h: number, s: number, l: number, a?: number): string;
  mix(colorA: string, colorB: string, t: number): string;
}

declare const dy: Dy;

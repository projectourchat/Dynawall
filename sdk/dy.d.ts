// Dynawall mod API v4 — typings for editor autocomplete.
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

type DyColor = string; // "#RRGGBB", "#RRGGBBAA", "#RGB" or white/black/clear/red/green/blue/yellow/orange/pink/purple/gray

interface DyStyle {
  w?: number; h?: number; fillW?: boolean; fillH?: boolean;
  pad?: number; padX?: number; padY?: number;
  bg?: DyColor; radius?: number;
  /** system glass panel behind the node. true = the glass look the user set for this mod (Settings); or force "frosted" | "bright" | "liquid" */
  glass?: boolean | "frosted" | "bright" | "liquid";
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
type DyNode = DyStack | DyText | DyImage | DyShape | DyBars | DyProgress | DyCanvas | DySpacer;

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
interface DySystem { cpu?: number; memory?: number; battery?: number; charging?: boolean; trashItems?: number; trashBytes?: number }
interface DyHttpResponse { ok: boolean; status: number; text: string; json(): any }
type DyEvent = "ready" | "tick" | "media" | "track" | "play" | "pause" | "seek" | "lyrics" | "lyricsState" | "line" | "options" | "paused";
type DyUnsub = () => void;

interface Dy {
  readonly apiVersion: number;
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

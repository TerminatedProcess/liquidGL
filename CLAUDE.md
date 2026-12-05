# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

`liquidGL` — a dependency-free, single-file browser library that turns fixed/sticky DOM elements into refracting "liquid glass" panes (WebGPU → WebGL2 → WebGL1 → CSS `backdrop-filter` fallback). Plain JS, no build step, no tests, no linter. The repo doubles as the demo site (liquidgl.naughtyduk.com).

## Running

Serve the **repo root** with any static server (e.g. `python -m http.server`) — `index.html` and `demos/*.html` load `/scripts/liquidGL.js` with root-absolute paths, so opening files directly or serving a subdirectory breaks them. Force a backend for testing with `?liquidGL-engine=webgpu|webgl2|webgl`.

Root `package.json`, `dev-tunnel.js` and `node_modules/` are gitignored local dev tooling (dev server + Cloudflare tunnel) and may not exist.

## Two copies of the library — keep them in sync

- `scripts/liquidGL.js`, `scripts/liquidGL-helper.js` — browser/CDN build (IIFE, sets `window.liquidGL`).
- `package/` — npm package `liquid-gl` (ESM). Its `liquidGL.js` is the **same file** with only a wrapper diff: `const liquidGL = (() => {`, an SSR guard `if (typeof window === "undefined") return;`, `return window.liquidGL;` and `export default liquidGL;`. The helper differs only by the SSR guard.

Any change to the library must be applied to both copies. Verify with `diff scripts/liquidGL.js package/liquidGL.js` — only those wrapper lines should differ. Version strings live in both file headers, `package/package.json`, and both READMEs (`README.md`, `package/README.md`).

## Architecture (`scripts/liquidGL.js`, ~9k lines, sections marked by `/* ---- */` banners)

- **NaughtyDOM** — the library's own DOM rasteriser (replaces html2canvas). Paints the `snapshot` element (default `body`) into a high-res canvas, which becomes the texture that lenses refract. Elements with `data-liquid-ignore` and `position: fixed` elements are skipped.
- **Render backends** — `WebGLBackend` and `WebGPUBackend` (WGSL sources in their own section) behind a common interface; `LiquidBackdropFilter` is the CSS fallback; `LiquidShadowCache` handles shadows. `ENGINE_CHAINS` defines fallback order.
- **`liquidGLRenderer`** — one shared renderer/canvas per page (`window.__liquidGLRenderer__`). Owns the snapshot (`captureSnapshot`, recaptured on resize, debounced), dynamic-element tracking (`addDynamicElement`, `_updateDynamicNodes`), automatic video compositing, the rAF render loop, fluid interaction, and lens z-ordering for stacked lenses.
- **`liquidGLLens`** — per-element wrapper: options, styles (restored on `destroy()`), tilt/drag/interaction listeners, runtime setters (`setTint`, `setDraggable`, …), `on.*` callbacks.
- **Public API** — `window.liquidGL(options)` (defaults object lists every option), `liquidGL.registerDynamic(selector|elements)`, `liquidGL.syncWith({ lenis, locomotiveScroll, gsap, ScrollTrigger })` which takes over the render loop for smooth-scroll libraries.

`liquidGL-helper.js` is an optional dev GUI (lazy-loads lil-gui) activated by the `helper: true` option.

## Constraints that shape the code

- All lenses share one canvas, so they must share the same effective `zIndex` (explicit option or highest CSS z-index among matched targets). `shadow` sits at `zIndex - 2`, the tilt helper canvas at `zIndex - 1`.
- Snapshot is async and static: dynamic content refracts live only if registered via `registerDynamic`; videos are auto-detected. CSS animations are not refracted.
- Large snapshots can exceed GPU texture limits; `resolution` and a smaller `snapshot` selector are the levers.
- New options must be honoured by every backend (WebGPU, WebGL, CSS fallback), as `tint` is — and documented in the README Parameters table.

## Demos

`demos/*.html` are self-contained pages, one per feature (stacked lenses, tint, aberration, fluid interaction, …); each has a matching thumbnail in `assets/images/`. Use the relevant demo to verify a change visually.

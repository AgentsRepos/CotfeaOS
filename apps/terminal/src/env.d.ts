/// <reference types="vite/client" />

// Vite provides a generic `*?inline` declaration; this exact declaration keeps
// vue-tsc happy for the xterm stylesheet import used by Terminal.vue.
declare module '@xterm/xterm/css/xterm.css?inline' {
  const css: string
  export default css
}

import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'

/**
 * Build the component as ONE self-contained ES module (dist/index.js).
 * vue / xterm / addon-fit are bundled in (nothing is external), so the client
 * can load it at runtime with import(manifest.entry) without an import map and
 * without any inline script (CSP script-src 'self').
 *
 * xterm's stylesheet is imported with `?inline` and injected by the component,
 * so no separate CSS file has to be fetched at runtime.
 */
export default defineConfig({
  plugins: [vue()],
  // Lib mode does not rewrite process.env.NODE_ENV. This file is loaded in the
  // browser with import(), so the shipped bundle must not touch Node globals.
  define: {
    'process.env.NODE_ENV': JSON.stringify('production'),
  },
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    target: 'es2022',
    sourcemap: false,
    cssCodeSplit: false,
    lib: {
      entry: 'src/index.ts',
      formats: ['es'],
      fileName: () => 'index.js',
    },
    // Vite 8 bundles with Rolldown. `rollupOptions` is the deprecated alias.
    rolldownOptions: {
      external: [],
    },
  },
})

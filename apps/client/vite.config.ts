import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'

// The client builds a pure static SPA. There is deliberately NO dev-server proxy:
// the browser calls the server API cross-origin (client :8080 -> server :8081),
// which is the contract this project ships with. serve.mjs does not proxy /api/*
// either, so adding a proxy here would only hide a broken deployment config.
export default defineConfig({
  plugins: [vue()],
  base: '/',
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    target: 'es2022',
    sourcemap: false,
  },
  server: {
    // Allow the build-time manifest scan to read ../terminal/manifest.json.
    fs: { allow: ['..'] },
  },
})

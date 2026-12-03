import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import localAtlas from './scripts/local-atlas-assets.mjs'

export default defineConfig({
  plugins: [react(), localAtlas()],
  server: {
    host: '127.0.0.1',
    port: 5173,
    proxy: {
      '/api': 'http://127.0.0.1:4173',
    },
  },
  build: {
    outDir: 'dist',
    sourcemap: true,
  },
})

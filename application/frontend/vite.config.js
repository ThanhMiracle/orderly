import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// `npm run dev` proxies /api and /media to the running stack (docker compose on :8080).
export default defineConfig({
  plugins: [react()],
  server: {
    proxy: {
      '/api': { target: process.env.API_URL || 'http://localhost:8080', changeOrigin: true },
      '/media': { target: process.env.API_URL || 'http://localhost:8080', changeOrigin: true },
    },
  },
})

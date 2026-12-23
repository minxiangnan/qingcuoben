import { randomInt } from 'node:crypto'
import { defineConfig, loadEnv } from 'vite'
import react from '@vitejs/plugin-react'

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, '../..', 'QCB_')
  const target = env.QCB_API || (env.QCB_PORT && 'http://127.0.0.1:' + env.QCB_PORT)
  return {
    plugins: [react()],
    server: {
      port: randomInt(20000, 60000),
      proxy: target ? { '/api': { target, ws: true, changeOrigin: true } } : undefined,
    },
  }
})

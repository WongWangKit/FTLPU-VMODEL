import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

// The reviewed working-tree atlas is a local asset, not the public snapshot.
export default function localAtlas() {
  const dir = new URL('../docs/connection-atlas/', import.meta.url)
  const local = existsSync(new URL('../config.json', import.meta.url)) && existsSync(new URL('manifest.json', dir))
  const files = local ? readdirSync(fileURLToPath(dir)).filter(n => /\.(png|drawio|tsv|zip|json)$/.test(n)) : []
  return { name: 'local-rtl-atlas', generateBundle() {
    for (const n of files) this.emitFile({ type: 'asset', fileName: 'local-atlas/' + n, source: readFileSync(new URL(n, dir)) })
  }, configureServer(server) {
    server.middlewares.use('/local-atlas', (req, res, next) => {
      const name = (req.url ?? '').split('?')[0].slice(1)
      if (!files.includes(name)) return next()
      res.setHeader('Content-Type', name.endsWith('.png') ? 'image/png' : name.endsWith('.json') ? 'application/json' : 'application/octet-stream')
      res.end(readFileSync(new URL(name, dir)))
    })
  } }
}



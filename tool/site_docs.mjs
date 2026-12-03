import assert from 'node:assert/strict'
import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

export const siteSources = [
  ['provider_standard.g.json', 'shared/provider/standard.json'],
  ['provider-config.schema.json', 'public/schemas/provider-config.schema.json'],
  ['rcx-profile.schema.json', 'public/schemas/rcx-profile.schema.json'],
]

function markdownFiles(directory, prefix = '') {
  return readdirSync(directory, { withFileTypes: true }).flatMap(entry => {
    const name = `${prefix}${entry.name}`
    if (entry.isSymbolicLink()) throw new Error(`Documentation must not contain symlinks: ${name}`)
    if (entry.isDirectory()) return markdownFiles(join(directory, entry.name), `${name}/`)
    return entry.isFile() && name.endsWith('.md') ? [name] : []
  }).sort()
}

export function synchronizeSite(root, { write = false } = {}) {
  const site = resolve(root, '../rainclash-site')
  const sitePackage = join(site, 'package.json')
  assert.ok(existsSync(sitePackage), 'Clone Hoxiee/rainclash-site beside RainClash at ../rainclash-site')
  assert.equal(JSON.parse(readFileSync(sitePackage, 'utf8')).name, 'rainclash-site', 'The sibling website must be the rainclash-site repository')
  const failures = []
  for (const [source, target] of siteSources) {
    const bytes = readFileSync(join(root, source))
    const destination = join(site, target)
    if (existsSync(destination) && readFileSync(destination).equals(bytes)) continue
    if (write) {
      mkdirSync(dirname(destination), { recursive: true })
      writeFileSync(destination, bytes)
    } else {
      failures.push(`${source} differs from ../rainclash-site/${target}; run node tool/site_docs.mjs --sync`)
    }
  }

  const content = join(site, 'content/docs')
  const sync = `after committing the source, run npm --prefix ../rainclash-site run docs:sync -- "${root}"`
  const manifest = readFileSync(join(root, 'docs/manifest.json'))
  const snapshotManifest = join(content, 'manifest.json')
  if (!existsSync(snapshotManifest) || !readFileSync(snapshotManifest).equals(manifest)) failures.push(`docs/manifest.json is stale; ${sync}`)
  const languages = Object.entries(JSON.parse(manifest).languages).filter(([, state]) => state.published).map(([language]) => language)
  const catalogue = JSON.parse(readFileSync(join(content, 'catalogue.json'), 'utf8'))
  assert.equal(catalogue.source.repository, 'https://github.com/Hoxiee/RainClash')
  assert.match(catalogue.source.commit, /^[a-f0-9]{40}$/)
  assert.ok(Array.isArray(catalogue.pages), 'Website catalogue has no page inventory; synchronize the website documentation')
  const pageFiles = [...new Set(catalogue.pages.map(page => page.file))].sort()
  const files = languages.flatMap(language => markdownFiles(join(root, 'docs', language)).map(file => `${language}/${file}`)).sort()
  const catalogueFiles = languages.flatMap(language => pageFiles.map(file => `${language}/${file}`)).sort()
  assert.deepEqual(catalogueFiles, files, 'Documentation inventory changed; synchronize the website documentation')
  for (const file of files) {
    const source = join(root, 'docs', ...file.split('/'))
    const destination = join(content, ...file.split('/'))
    if (!existsSync(destination) || !readFileSync(destination).equals(readFileSync(source))) {
      failures.push(`docs/${file} is stale; ${sync}`)
    }
  }
  assert.equal(failures.length, 0, failures.join('\n'))
  return { exports: siteSources.length, documents: files.length }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const arguments_ = process.argv.slice(2)
    assert.ok(arguments_.length <= 1 && (!arguments_.length || ['--check', '--sync'].includes(arguments_[0])), 'Usage: node tool/site_docs.mjs [--check|--sync]')
    const root = fileURLToPath(new URL('../', import.meta.url))
    const result = synchronizeSite(root, { write: arguments_[0] === '--sync' })
    console.log(`Verified ${result.exports} website exports and ${result.documents} documents against the application checkout.`)
  } catch (error) {
    console.error(error.message)
    process.exitCode = 1
  }
}

// Licence guard for the Vela bundle. Usage:
//   node check-licenses.mjs <metafile> [--out-dir <repo root>]
//   node check-licenses.mjs --self-test
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const allowed = new Set(['MIT', 'Apache-2.0', 'ISC', 'BSD-2-Clause', 'BSD-3-Clause'])
const banned = new Set(['pinets', '@luxalgo/vela-pinets', '@luxalgo/vela-pro'])

// "node_modules/@scope/name/dist/x.js" -> "@scope/name"; nested node_modules resolve to the innermost.
function packagesIn(metafile) {
  const found = new Map()
  for (const input of Object.keys(metafile.inputs)) {
    const at = input.lastIndexOf('node_modules/')
    if (at < 0) continue
    const parts = input.slice(at + 'node_modules/'.length).split('/')
    const name = parts[0].startsWith('@') ? `${parts[0]}/${parts[1]}` : parts[0]
    found.set(name, input.slice(0, at + 'node_modules/'.length) + name)
  }
  return found
}

function licenseOf(manifest) {
  const l = manifest.license ?? manifest.licenses
  if (typeof l === 'string') return l
  if (Array.isArray(l)) return l.map((x) => x.type ?? x).join(' OR ')
  return l?.type ?? 'UNKNOWN'
}

// Returns { packages, problems }; reads manifests under `root`.
export function audit(metafile, root) {
  const packages = []
  const problems = []
  for (const [name, dir] of [...packagesIn(metafile)].sort(([a], [b]) => a.localeCompare(b))) {
    if (banned.has(name)) problems.push(`banned package in bundle: ${name}`)
    const manifestPath = join(root, dir, 'package.json')
    if (!existsSync(manifestPath)) {
      if (!banned.has(name)) problems.push(`no package.json for ${name}`)
      continue
    }
    const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'))
    const license = licenseOf(manifest)
    if (!allowed.has(license)) problems.push(`licence not allowed: ${name} is ${license}`)
    packages.push({ name, dir: join(root, dir), version: manifest.version, license })
  }
  return { packages, problems }
}

function writeOutputs({ packages }, outDir) {
  const notice = readFileSync(join(here, 'node_modules/@luxalgo/vela/NOTICE'), 'utf8')
  const rows = packages.map((p) => `| ${p.name} | ${p.version} | ${p.license} |`)
  writeFileSync(join(outDir, 'THIRD_PARTY_NOTICES.md'), [
    '# Third-party notices',
    '',
    'ChartKit vendors a bundle of the packages below. Licence texts are in `LICENSES/`.',
    '',
    '| Package | Version | Licence |',
    '|---|---|---|',
    ...rows,
    '',
    '## Vela NOTICE',
    '',
    '```text',
    notice.trimEnd(),
    '```',
    '',
  ].join('\n'))
  const licenses = join(outDir, 'LICENSES')
  mkdirSync(licenses, { recursive: true })
  for (const p of packages) {
    const file = readdirSync(p.dir).find((f) => /^licen[sc]e(\.(md|txt))?$/i.test(f))
    if (!file) throw new Error(`no licence file in ${p.name}`)
    copyFileSync(join(p.dir, file), join(licenses, `${p.name.replaceAll('/', '-')}.txt`))
  }
}

function selfTest() {
  const real = JSON.parse(readFileSync(join(here, 'meta.json'), 'utf8'))
  const doctored = { inputs: { ...real.inputs, 'node_modules/pinets/dist/index.js': { bytes: 1 } } }
  const { problems } = audit(doctored, here)
  console.error(problems.join('\n'))
  process.exit(problems.some((p) => p.includes('pinets')) ? 1 : 0)
}

const args = process.argv.slice(2)
if (args.includes('--self-test')) selfTest()
const metaPath = args.find((a) => !a.startsWith('--'))
if (!metaPath) {
  console.error('usage: check-licenses.mjs <metafile> [--out-dir <dir>] | --self-test')
  process.exit(2)
}
const outIndex = args.indexOf('--out-dir')
const outDir = resolve(outIndex >= 0 ? args[outIndex + 1] : join(here, '../..'))
const result = audit(JSON.parse(readFileSync(metaPath, 'utf8')), here)
if (result.problems.length > 0) {
  console.error(result.problems.join('\n'))
  process.exit(1)
}
writeOutputs(result, outDir)
console.log(`licence check passed: ${result.packages.length} packages`)

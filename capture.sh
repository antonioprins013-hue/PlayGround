#!/usr/bin/env bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL.}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to an evidence directory outside the project.}"
/usr/bin/time -p mkdir -p "$CAPTURE_DIR"
/usr/bin/time -p node --input-type=module <<'NODE'
import { createRequire } from 'node:module'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

const runtime = join(process.env.HOME, '.local/share/omgithub-playwright')
const require = createRequire(join(runtime, 'package.json'))
const { chromium } = require('playwright')
const config = JSON.parse(readFileSync(join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'))
if (process.platform === 'linux') process.env.DISPLAY ||= ':' + readFileSync(join(runtime, 'display'), 'utf8').trim()
const url = process.env.CAPTURE_URL
const output = process.env.CAPTURE_DIR
const origin = new URL(url).origin
const failures = []
let browser
let infrastructureFailure = false
let scriptFailure = false

try {
  console.time('browser launch')
  try {
    browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 })
  } catch (error) {
    infrastructureFailure = true
    throw new Error(`Browser launch failed: ${error.message}`)
  }
  console.timeEnd('browser launch')
  for (const [name, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
    console.time(`capture ${name}`)
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 }).catch(error => {
      infrastructureFailure = true
      throw new Error(`Could not create browser page (${name}): ${error.message}`)
    })
    const pageErrors = []
    page.on('pageerror', error => pageErrors.push(error.message))
    // The preview CDN may retain static assets for hours after a restart; request fresh copies.
    for (const assetName of ['game.js', 'style.css']) {
      await page.route(`${origin}/${assetName}*`, route => {
        const asset = new URL(route.request().url())
        asset.searchParams.set('capture', String(Date.now()))
        return route.continue({ url: asset.toString() })
      })
    }
    page.on('response', response => {
      if (new URL(response.url()).origin === origin && response.status() >= 400) {
        failures.push(`HTTP ${response.status()} for ${response.url()}`)
      }
    })
    let response
    try {
      response = await page.goto(url, { waitUntil: 'domcontentloaded', timeout: 45000 })
    } catch (error) {
      infrastructureFailure = true
      console.error(`Temporary navigation failure (${name}): ${error.message}`)
      await page.close().catch(() => {})
      break
    }
    if (!response?.ok()) {
      const status = response?.status()
      const message = `Preview returned HTTP ${status ?? 'no response'} (${name})`
      console.error(message)
      if (!response || [408, 429, 500, 502, 503, 504].includes(status)) infrastructureFailure = true
      else failures.push(message)
    }
    let hasRenderedApp = false
    try {
      await page.locator('#app > *').first().waitFor({ state: 'visible', timeout: 10000 })
      hasRenderedApp = true
    } catch {
      failures.push(`Application did not render visible content into #app (${name})`)
    }
    // Save evidence even when the app has a rendering defect.
    try {
      await page.screenshot({ path: join(output, `final-${name}.png`), fullPage: true, timeout: 30000 })
    } catch (error) {
      scriptFailure = true
      failures.push(`Could not save ${name} screenshot: ${error.message}`)
    }
    if (pageErrors.length) failures.push(...pageErrors.map(message => `Browser runtime error (${name}): ${message}`))
    if (!hasRenderedApp) failures.push(`No rendered application content found (${name})`)
    await page.close().catch(error => {
      infrastructureFailure = true
      failures.push(`Could not close ${name} page: ${error.message}`)
    })
    console.timeEnd(`capture ${name}`)
  }
} catch (error) {
  console.error(error)
  if (!infrastructureFailure) scriptFailure = true
} finally {
  if (browser) {
    console.time('browser close')
    await browser.close().catch(error => { console.error(error); infrastructureFailure = true })
    console.timeEnd('browser close')
  }
}
for (const failure of failures) console.error(failure)
if (infrastructureFailure) process.exitCode = 75
else if (scriptFailure || failures.length) process.exitCode = 1
NODE

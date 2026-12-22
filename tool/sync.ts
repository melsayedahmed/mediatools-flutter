/**
 * Bring the tool list, limits and texts over from the website's code, so both
 * stay the same. Run from the website's folder after changing them there:
 *
 *   npx tsx ../mediatools-flutter/tool/sync.ts
 */
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

type Json = Record<string, any>;

async function main() {
  const app = resolve(dirname(fileURLToPath(import.meta.url)), '..');
  const web = process.cwd();
  const load = (file: string) => import(pathToFileURL(join(web, 'packages/shared/src', file)).href);
  const { LISTED_TOOLS } = await load('tools.ts');
  const { FORMATS } = await load('formats.ts');
  const { PLATFORMS } = await load('platforms.ts');
  const { ERROR_CODES } = await load('errors.ts');
  const { PLAYLIST_HEIGHTS } = await load('api.ts');

  const formats = Object.fromEntries(Object.values<Json>(FORMATS).map((f) => [f.id, { kind: f.kind, label: f.label, extensions: f.extensions }]));
  const tools = LISTED_TOOLS.map((t: Json) => ({
    id: t.id, icon: t.icon, categories: t.categories, popular: t.popular ?? false, ai: t.ai ?? null, instant: t.instant ?? false,
    formats: t.input.formats, minFiles: t.input.minFiles, maxFiles: t.input.maxFiles, fields: t.fields,
  }));
  const platforms = Object.values<Json>(PLATFORMS).map((p) => ({ id: p.id, name: p.name, domains: p.domains, color: p.color }));
  mkdirSync(join(app, 'assets/i18n'), { recursive: true });
  writeFileSync(join(app, 'assets/registry.json'), JSON.stringify({ tools, formats, platforms, heights: PLAYLIST_HEIGHTS }));

  for (const lang of ['ar', 'en']) {
    const all: Json = JSON.parse(readFileSync(join(web, `apps/web/messages/${lang}.json`), 'utf8'));
    const own: Json = JSON.parse(readFileSync(join(app, `tool/strings/${lang}.json`), 'utf8'));
    const ids = new Set(tools.map((t: Json) => t.id));
    const keep = (o: Json, test: (k: string) => boolean) => Object.fromEntries(Object.entries(o).filter(([k]) => test(k)));
    const used = new Set<string>(tools.flatMap((t: Json) => t.fields.map((f: Json) => f.key)));
    const texts: Json = {
      tools: keep(all.tools, (k) => ids.has(k)),
      fields: keep(all.fields, (k) => used.has(k)),
      categories: Object.fromEntries(Object.entries<Json>(all.categories).map(([k, v]) => [k, { title: v.title }])),
      errors: keep(all.errors, (k) => k in ERROR_CODES),
      units: all.units, validation: all.validation, contentTypes: all.contentTypes, downloader: all.downloader, playlist: all.playlist, mediaInfo: all.mediaInfo,
    };
    for (const [k, v] of Object.entries<Json>(own)) texts[k] = texts[k] ? { ...texts[k], ...v } : v;
    writeFileSync(join(app, `assets/i18n/${lang}.json`), JSON.stringify(texts));
  }
  console.log(`${tools.length} tools, ${Object.keys(formats).length} formats`);
}

void main();

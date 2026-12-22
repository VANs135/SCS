/**
 * 把 Godot Web 导出目录 + 本站中继服务端组装成可上传的 FunctionWeb 源目录。
 *
 * 用法：node web/prepare_deploy.mjs --export-dir <Godot Web 导出目录> [--output-dir <新目录>]
 * 输出：JSON { ok, data: { source_dir, execution_config, deploy_type, file_count, total_size_bytes } }
 *
 * 约定（与平台 FunctionWeb 契约一致）：
 *   - 默认在临时目录生成源目录。指定 --output-dir 时创建新目录，避免覆盖旧包。
 *   - build.sh 把运行所需文件复制到 dist/，run.sh 在前台启动 node server.mjs；
 *   - 运行时端口 8000，由执行配置的 PORT 注入；不引第三方依赖。
 */
import { mkdtemp, mkdir, copyFile, writeFile, readdir, stat, readFile } from 'node:fs/promises';
import { createReadStream } from 'node:fs';
import { createHash } from 'node:crypto';
import { pipeline } from 'node:stream/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { enhanceHtml } from './enhance_export.mjs';
import { buildRoster } from './staff_api.mjs';

/** 静态文件内容哈希：作为强 ETag，内容变则 ETag 变，浏览器二次打开可走 304。 */
async function sha1File(file) {
  const hash = createHash('sha1');
  await pipeline(createReadStream(file), hash);
  return hash.digest('hex');
}

const here = path.dirname(fileURLToPath(import.meta.url));

function argValue(name) {
  const at = process.argv.indexOf(name);
  return at >= 0 ? process.argv[at + 1] : '';
}

function fail(code, message) {
  console.log(JSON.stringify({ ok: false, error: { code, message } }));
  process.exit(2);
}

const exportDir = argValue('--export-dir');
if (!exportDir) fail('INVALID_ARGUMENT', 'Expected --export-dir <godot web export dir>.');

const absExport = path.resolve(exportDir);
const names = await readdir(absExport);
const files = [];
for (const name of names) {
  const info = await stat(path.join(absExport, name));
  if (info.isFile()) files.push({ name, size: info.size });
}
if (!files.some((f) => f.name === 'index.html')) fail('INDEX_MISSING', 'index.html not found in export dir.');
if (files.some(f => !/^index(?:[._-][a-z0-9_-]+)*\.(?:html|js|css|pck|wasm|png|ico|webmanifest|svg|webp)$/i.test(f.name)))
  fail('UNEXPECTED_EXPORT_FILE', 'Use a clean Godot export directory containing only index.* assets.');
if (files.some((f) => /[\\/:*?"<>|\s]/.test(f.name))) fail('BAD_FILENAME', 'Export file name contains unsupported characters.');

const dest = argValue('--output-dir');
const sourceDir = dest ? path.resolve(dest) : await mkdtemp(path.join(os.tmpdir(), 'scs-relay-web-'));
if (dest) await mkdir(sourceDir);
await mkdir(path.join(sourceDir, 'html'), { recursive: true });
for (const f of files) {
  if (f.name === 'index.html') {
    const html = await readFile(path.join(absExport, f.name), 'utf8');
    await writeFile(path.join(sourceDir, 'html', f.name), enhanceHtml(html));
  } else {
    await copyFile(path.join(absExport, f.name), path.join(sourceDir, 'html', f.name));
  }
}

const routes = [['/', { html: 'index.html' }], ['/index.html', { html: 'index.html' }]];
const fileMeta = {};
for (const f of files) {
  if (f.name === 'index.html') continue;
  routes.push([`/${f.name}`, { file: f.name }]);
  fileMeta[f.name] = { etag: `"${await sha1File(path.join(absExport, f.name))}"`, size: f.size };
}
await writeFile(path.join(sourceDir, 'static-routes.json'), JSON.stringify(routes));
await writeFile(path.join(sourceDir, 'etags.json'), JSON.stringify(fileMeta));
await copyFile(path.join(here, 'relay_server.mjs'), path.join(sourceDir, 'server.mjs'));
await copyFile(path.join(here, 'relay_lobby.mjs'), path.join(sourceDir, 'relay_lobby.mjs'));
await copyFile(path.join(here, 'staff_api.mjs'), path.join(sourceDir, 'staff_api.mjs'));
await copyFile(path.join(here, '..', 'data', 'ai', 'staff_persona.json'), path.join(sourceDir, 'staff-persona.json'));
await copyFile(path.join(here, 'compress_assets.mjs'), path.join(sourceDir, 'compress.mjs'));
await writeFile(path.join(sourceDir, 'staff-units.json'), JSON.stringify(await buildRoster()));

const pkg = {
  name: 'scs-relay-web', version: '1.0.0', private: true, type: 'module',
  engines: { node: '>=20' }, scripts: { start: 'node server.mjs' },
};
await writeFile(path.join(sourceDir, 'package.json'), JSON.stringify(pkg, null, 2));
await writeFile(path.join(sourceDir, 'package-lock.json'), JSON.stringify({
  name: pkg.name, version: pkg.version, lockfileVersion: 3, requires: true,
  packages: { '': { name: pkg.name, version: pkg.version, engines: pkg.engines } },
}, null, 2));
await writeFile(path.join(sourceDir, 'build.sh'),
  '#!/bin/sh\nset -eu\nmkdir -p dist\ncp server.mjs relay_lobby.mjs staff_api.mjs staff-persona.json staff-units.json static-routes.json etags.json run.sh package.json dist/\ncp -R html dist/html\nnode compress.mjs dist/html\nchmod 755 dist/run.sh\ntest -f dist/server.mjs && test -f dist/run.sh && test -f dist/html/index.html && test -f dist/html/index.pck\n', { mode: 0o755 });
await writeFile(path.join(sourceDir, 'run.sh'),
  '#!/bin/sh\nset -eu\nexec node server.mjs\n', { mode: 0o755 });
const config = path.join(sourceDir, 'execution-config.json');
await writeFile(config, JSON.stringify({
  schema_version: 1,
  build: { runtime_key: 'nodejs20', build_script: 'build.sh', output_dir: 'dist', environment: {}, timeout_seconds: 3600 },
  runtime: { runtime_key: 'nodejs20', start_script: 'run.sh', port: 8000, environment: { PORT: '8000' } },
}, null, 2));

console.log(JSON.stringify({
  ok: true,
  data: {
    source_dir: sourceDir,
    execution_config: config,
    deploy_type: 'function-web',
    file_count: files.length,
    total_size_bytes: files.reduce((sum, f) => sum + f.size, 0),
  },
}));

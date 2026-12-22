/**
 * 为 Godot Web 导出的大文件生成 Brotli 预压缩副本（*.br），供 server.mjs 按 Accept-Encoding 返回。
 * 在部署构建阶段（build.sh）运行，零第三方依赖，兼容 Node.js 20。
 *
 * 用法：node compress_assets.mjs <html 目录>
 */
import { readdir, stat, unlink } from 'node:fs/promises';
import { createReadStream, createWriteStream } from 'node:fs';
import { pipeline } from 'node:stream/promises';
import { constants, createBrotliCompress } from 'node:zlib';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const TARGETS = /\.(wasm|pck|js)$/i;
const MIN_SIZE = 1024;

export async function compressDir(dir) {
  const abs = path.resolve(dir);
  const names = (await readdir(abs)).filter((n) => TARGETS.test(n));
  const done = [];
  for (const name of names) {
    const src = path.join(abs, name);
    const info = await stat(src);
    if (!info.isFile() || info.size < MIN_SIZE) continue;
    const dest = src + '.br';
    await pipeline(
      createReadStream(src),
      createBrotliCompress({
        params: {
          [constants.BROTLI_PARAM_QUALITY]: 5,
          [constants.BROTLI_PARAM_SIZE_HINT]: info.size,
        },
      }),
      createWriteStream(dest),
    );
    const out = await stat(dest);
    // 压不小就删掉副本，服务端会回退到原文件。
    if (out.size >= info.size) {
      await unlink(dest);
      continue;
    }
    done.push({ name, raw: info.size, br: out.size });
  }
  return done;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const dir = process.argv[2] || '';
  if (!dir) {
    console.error('expected <html dir>');
    process.exit(2);
  }
  const done = await compressDir(dir);
  for (const item of done) console.log(`${item.name} ${item.raw} -> ${item.br}`);
}

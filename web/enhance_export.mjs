/**
 * 给 Godot Web 导出的 index.html 注入移动端增强（幂等）：
 *   - 视口/主题 meta 与禁用手势滚动、长按菜单的 CSS；
 *   - 安卓触屏首次点击后请求全屏并锁定横屏，隐藏 Chrome 顶部地址栏。
 *
 * 用法：node web/enhance_export.mjs --export-dir <Godot Web 导出目录>
 */
import { readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const MARK = 'scs-mobile-enhance';

export function enhanceHtml(html) {
  if (html.includes(MARK)) return html;

  const headInject = `<!-- ${MARK} -->
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="theme-color" content="#0b0907">
<style id="${MARK}-css">
  html, body { margin: 0; padding: 0; width: 100%; height: 100%; overflow: hidden; background: #0b0907; overscroll-behavior: none; }
  body { touch-action: none; -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; }
  canvas { display: block; touch-action: none; outline: none; }
</style>
`;

  const bodyInject = `<!-- ${MARK}-js -->
<script id="${MARK}-js">
(function () {
  var isTouch = ('ontouchstart' in window) || (navigator.maxTouchPoints && navigator.maxTouchPoints > 0);
  if (!isTouch) return;
  var done = false;
  var pending = false;
  function fsEl() {
    return document.fullscreenElement || document.webkitFullscreenElement || null;
  }
  function lockLandscape() {
    try {
      if (screen.orientation && screen.orientation.lock) {
        var p = screen.orientation.lock('landscape');
        if (p && p.catch) p.catch(function () {});
      }
    } catch (e) {}
  }
  function enter() {
    if (done || pending) return;
    if (fsEl()) { done = true; lockLandscape(); return; }
    var el = document.documentElement;
    var fn = el.requestFullscreen || el.webkitRequestFullscreen;
    if (!fn) { done = true; return; }
    pending = true;
    try {
      var p = fn.call(el, { navigationUI: 'hide' });
      if (p && p.then) {
        p.then(function () { pending = false; done = true; lockLandscape(); },
               function () { pending = false; });
      } else {
        pending = false;
        done = true;
        lockLandscape();
      }
    } catch (e) {
      pending = false;
    }
  }
  document.addEventListener('touchend', enter, { passive: true });
  document.addEventListener('pointerup', enter, { passive: true });
  document.addEventListener('click', enter, { passive: true });
  document.addEventListener('fullscreenchange', function () { if (fsEl()) lockLandscape(); });
  document.addEventListener('webkitfullscreenchange', function () { if (fsEl()) lockLandscape(); });
})();
</script>
`;

  let out = html;
  if (out.includes('</head>')) out = out.replace('</head>', `${headInject}</head>`);
  else out = headInject + out;
  if (out.includes('</body>')) out = out.replace('</body>', `${bodyInject}</body>`);
  else out = out + bodyInject;
  return out;
}

export async function enhanceExportDir(dir) {
  const indexPath = path.join(path.resolve(dir), 'index.html');
  const html = await readFile(indexPath, 'utf8');
  const patched = enhanceHtml(html);
  if (patched !== html) await writeFile(indexPath, patched);
  return patched !== html;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const at = process.argv.indexOf('--export-dir');
  const dir = at >= 0 ? process.argv[at + 1] : '';
  if (!dir) {
    console.log(JSON.stringify({ ok: false, error: 'expected --export-dir <dir>' }));
    process.exit(2);
  }
  const changed = await enhanceExportDir(dir);
  console.log(JSON.stringify({ ok: true, changed }));
}

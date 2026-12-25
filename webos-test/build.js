// Creates dist/*.ipk. With LINK=https://…/share/… the link is already filled in on the TV.
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const link = (process.env.LINK || '').trim();
if (link && !/^https?:\/\/[^/]+\/share\/[\w-]+\/?$/.test(link)) {
    console.error('LINK must be a share link, for example https://example.com/share/code');
    process.exit(1);
}

process.chdir(__dirname);
fs.rmSync('build', { recursive: true, force: true });
fs.rmSync('dist', { recursive: true, force: true });
fs.cpSync('app', 'build', { recursive: true });
fs.copyFileSync('node_modules/hls.js/dist/hls.min.js', 'build/hls.min.js');
fs.writeFileSync('build/link.js', `window.SHARE_LINK = ${JSON.stringify(link)};\n`);

const cli = path.join('node_modules', '@webos-tools', 'cli', 'bin', 'ares-package.js');
execFileSync(process.execPath, [cli, '--no-minify', '--outdir', 'dist', 'build'], { stdio: 'inherit' });

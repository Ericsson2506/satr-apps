// Creates dist/satr-<version>.ipk. SERVER=http://… builds an app for another site, such as the one in the tests.
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const esbuild = require('esbuild');

process.chdir(__dirname);
// All apps share one version.
const version = /^version: (\d+\.\d+\.\d+)/m.exec(fs.readFileSync('../app/pubspec.yaml', 'utf8'))[1];
const server = (process.env.SERVER || 'https://satr.wnryba.pl').replace(/\/$/, '');

fs.rmSync('build', { recursive: true, force: true });
fs.rmSync('dist', { recursive: true, force: true });
fs.cpSync('app', 'build', { recursive: true });
const info = JSON.parse(fs.readFileSync('app/appinfo.json', 'utf8'));
fs.writeFileSync('build/appinfo.json', JSON.stringify({ ...info, version }, null, 4));

// The list is shared with the other apps.
const news = JSON.parse(fs.readFileSync('../app/assets/whats_new.json', 'utf8'))
    .map((item) => ({ version: item.version, news: item.news.filter(({ on }) => on.includes('webos')).map(({ text }) => text) }))
    .filter((item) => item.news.length);

esbuild.buildSync({
    entryPoints: { app: 'src/main.js', style: 'src/style.css' },
    bundle: true,
    outdir: 'build',
    // The engine of webOS 6, on TVs from 2021. Newer TVs have newer ones.
    target: 'chrome79',
    charset: 'utf8',
    define: { SERVER: JSON.stringify(server), VERSION: JSON.stringify(version), NEWS: JSON.stringify(news) },
});

const cli = path.join('node_modules', '@webos-tools', 'cli', 'bin', 'ares-package.js');
execFileSync(process.execPath, [cli, '--no-minify', '--outdir', 'dist', 'build'], { stdio: 'inherit' });
fs.renameSync(`dist/${info.id}_${version}_all.ipk`, `dist/satr-${version}.ipk`);

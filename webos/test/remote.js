// Uses the app like a person with a remote, in the engine of webOS 6. Needs "SERVER=http://127.0.0.1:4004 npm run package",
// ../app/smoke/site.js on 4004 and ../app/smoke/browser-stream.js on 3333. BROWSER is the path of Chromium 79. Saves pictures in test/screens.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const puppeteer = require('puppeteer-core');

const SITE = 'http://127.0.0.1:4004';
const screens = path.join(__dirname, 'screens');
const BACK = 461;

(async () => {
    fs.mkdirSync(screens, { recursive: true });
    const browser = await puppeteer.launch({
        executablePath: process.env.BROWSER,
        defaultViewport: { width: 1920, height: 1080 },
        args: ['--no-sandbox', '--autoplay-policy=no-user-gesture-required', '--disable-features=WebRtcHideLocalIpsWithMdns'],
    });
    const page = (await browser.pages())[0];
    const errors = [];
    page.on('pageerror', (error) => errors.push(error.message));
    page.on('console', (message) => message.type() === 'error' && console.log('CONSOLE', message.text()));

    const tell = (action) => fetch(`${SITE}/test/${action}`, { method: 'POST' });
    const shot = (name) => page.screenshot({ path: path.join(screens, `${name}.png`) });
    const text = () => page.evaluate(() => document.body.innerText);
    const focused = () => page.evaluate(() => {
        const name = document.activeElement.querySelector('.name');
        return name ? name.innerText : document.activeElement.getAttribute('aria-label') || document.activeElement.innerText;
    });
    const press = (key) => (key === BACK
        // A computer has no such key.
        ? page.evaluate((code) => {
            const event = new Event('keydown', { bubbles: true, cancelable: true });
            Object.defineProperty(event, 'keyCode', { value: code });
            document.activeElement.dispatchEvent(event);
        }, key)
        : page.keyboard.press(key));
    /** Waits until the check in the page holds. */
    const until = async (name, check, ...values) => {
        await page.waitForFunction(check, { timeout: 20000 }, ...values).catch(async () => {
            await shot('failed');
            throw new Error(`${name}. On the screen: ${await text()}`);
        });
        console.log('ok', name);
    };
    const shows = (part) => until(`shows "${part}"`, (value) => document.body.innerText.includes(value), part);
    const plays = async (name) => {
        await until(`${name}: the picture is there`, () => document.querySelector('.watch.playing video') && document.querySelector('video').currentTime > 0);
        const before = await page.evaluate(() => document.querySelector('video').currentTime);
        await until(`${name}: the picture moves`, (time) => document.querySelector('video').currentTime > time + .5, before);
    };

    try {
        console.log(await browser.version());
        await tell('wait');
        await page.goto(`file://${path.join(__dirname, '..', 'build', 'index.html')}`);
        await shows('KTPM-RXQD');
        await until('shows the QR code', () => document.querySelector('.qr path'));
        await shot('login');
        await tell('expire');
        await until('asks for a new code', async () => performance.getEntriesByType('resource').filter((entry) => /devices\/login$/.test(entry.name)).length > 1);
        await tell('approve');

        await shows('Drugi');
        await shows('2 osoby online');
        assert.match(await focused(), /^Test/);
        await shot('list');
        await press('ArrowRight');
        assert.match(await focused(), /^Drugi/);
        await press('ArrowUp');
        assert.equal(await focused(), 'Konto');
        await press('ArrowDown');
        assert.match(await focused(), /^Drugi/);
        await press('ArrowLeft');

        // A stream that starts does not take the focus away.
        await tell('live');
        await shows('Nowy');
        assert.match(await focused(), /^Test/);
        await tell('live');
        await until('the ended stream goes away', () => !document.body.innerText.includes('Nowy'));

        await press('Enter');
        await plays('first stream');
        await shows('Ogląda 1 osoba');
        await shot('stream');
        await until('the bar hides', () => !document.querySelector('.bar.shown'));
        await press('Enter');
        await until('the bar comes back', () => document.querySelector('.bar.shown'));
        await press('ArrowRight');
        await until('changes the stream', () => document.querySelector('.title').innerText.includes('Drugi'));
        await plays('second stream');

        // The connection breaks.
        await page.evaluate(() => { window.OldSocket = WebSocket; window.WebSocket = function () { throw new Error('test'); }; });
        await press('ArrowLeft');
        await shows('Serwer streamów nie odpowiada');
        await shot('waiting');
        await page.evaluate(() => { window.WebSocket = window.OldSocket; });
        await plays('after a break');

        // Another app is on the screen.
        const hide = (hidden) => page.evaluate((value) => {
            Object.defineProperty(document, 'hidden', { value, configurable: true });
            document.dispatchEvent(new Event('visibilitychange'));
        }, hidden);
        await hide(true);
        assert.equal(await page.evaluate(() => document.querySelector('video').srcObject), null);
        await hide(false);
        await plays('after another app');

        await press(BACK);
        await shows('Na żywo');
        await until('the focus is on the same stream', () => document.activeElement.innerText.includes('Test'));
        await press('ArrowUp');
        await press('Enter');
        await shows('Wyloguj telewizor');
        await shot('account');
        await press(BACK);
        await shows('Drugi');

        // The first start after an update.
        await page.evaluate(() => localStorage.setItem('seenVersion', '0.1.0'));
        await page.reload();
        await shows('Co nowego');
        await shot('news');
        await press('Enter');
        await shows('Drugi');
        await page.reload();
        await shows('Drugi');

        // The person signs the TV out on the site.
        await tell('wait');
        await tell('revoke');
        await shows('Telewizor został wylogowany.');
        assert.equal(await page.evaluate(() => localStorage.getItem('key')), null);
        await tell('approve');
        await shows('Drugi');

        await press('ArrowUp');
        await press('Enter');
        await press('ArrowRight');
        await press('ArrowRight');
        assert.equal(await focused(), 'Wyloguj telewizor');
        await tell('wait');
        await press('Enter');
        await shows('Zaloguj telewizor');
        await tell('approve');
        assert.deepEqual(errors, []);
        console.log('PASSED');
    } finally {
        await browser.close();
    }
})().catch((error) => {
    console.error('FAILED', error.message);
    process.exit(1);
});

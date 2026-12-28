// Puts the button for the screen on a key of HubDeck, which runs in its test mode without a deck, and presses it.
// Usage: node hubdeck.js <data folder of that HubDeck> <port of its DevTools>. Needs the "playwright-core" package.
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright-core');

const [data, devTools] = process.argv.slice(2);
const wait = (seconds) => new Promise((resolve) => setTimeout(resolve, seconds * 1000));

async function until(what, look) {
    for (let i = 0; i < 40; i++) {
        const found = await Promise.resolve().then(look).catch(() => null);
        if (found) return found;
        await wait(1);
    }
    throw new Error(`HubDeck: ${what}`);
}

async function main() {
    const browser = await until('no DevTools', () => chromium.connectOverCDP(`http://127.0.0.1:${devTools}`));
    const page = await until('no window', () => browser.contexts()[0]?.pages().find((page) => page.url().includes('tauri.localhost')));
    const invoke = (command) => page.evaluate((command) => window.__TAURI_INTERNALS__.invoke(command, {}), command);
    const token = fs.readFileSync(path.join(data, 'api-token'), 'utf8').trim();
    const port = fs.readFileSync(path.join(data, 'api-http-port'), 'utf8').trim();
    const post = async (route, body) => {
        const answer = await fetch(`http://127.0.0.1:${port}/api/${route}`, {
            method: 'POST', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' }, body: JSON.stringify(body),
        });
        if (!answer.ok) throw new Error(`HubDeck: ${route} ${answer.status} ${await answer.text()}`);
    };

    const plugin = await until('the plugin did not connect', async () => (await invoke('plugins_list')).find((plugin) => plugin.id === 'pl.wnryba.satr' && plugin.connected));
    console.log('PLUGIN', JSON.stringify(plugin));
    const actions = (await invoke('actions_list')).actions.filter((action) => action.id.startsWith('pl.wnryba.satr/'));
    console.log('ACTIONS', actions.map((action) => action.name).join(', '));
    if (actions.length !== 3) throw new Error('HubDeck: not all buttons are offered');

    const { active } = await invoke('engine_state');
    for (const [index, action] of actions.entries()) await post(`profiles/${active}/controls`, { control: `keys.${index}`, binding: { action: action.id, params: {}, look: {} } });
    for (const [index, action] of actions.entries()) {
        const image = await until(`${action.name} has no picture`, async () => (await invoke('live_looks')).looks[`keys.${index}`]?.image);
        console.log(`SCREEN deck-hubdeck-${index} ${image.split(',')[1]}`);
    }
    await post('test/input', { kind: 'keys', index: actions.findIndex((action) => action.id.endsWith('.screen')), gesture: 'press' });
    await wait(3);
    console.log('HUBDECK PASSED');
    process.exit();
}

main().catch((error) => { console.error(error); process.exit(1); });

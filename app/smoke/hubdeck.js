// Puts the three buttons on the keys of HubDeck, which runs in its test mode without a deck, and presses the one for the screen.
// Usage: node hubdeck.js <data folder of that HubDeck>
const fs = require('node:fs');
const path = require('node:path');

const data = process.argv[2];
const wait = (seconds) => new Promise((resolve) => setTimeout(resolve, seconds * 1000));
const read = (name) => fs.readFileSync(path.join(data, name), 'utf8').trim();

async function api(route, body) {
    const answer = await fetch(`http://127.0.0.1:${read('api-http-port')}/api/${route}`, {
        method: body ? 'POST' : 'GET',
        headers: { Authorization: `Bearer ${read('api-token')}`, 'Content-Type': 'application/json' },
        body: body && JSON.stringify(body),
    });
    if (!answer.ok) throw new Error(`${route}: ${answer.status} ${await answer.text()}`);
    return answer.json();
}

async function until(look) {
    for (let i = 0; ; i++) {
        try { return await look(); } catch (error) { if (i === 30) throw error; }
        await wait(1);
    }
}

async function main() {
    const profiles = await until(() => api('profiles'));
    // The keys are drawn once the window is open.
    await until(() => api('deck/keys'));
    const profile = profiles.active ?? profiles.profiles[0].id;
    console.log('PROFILE', profile);
    await api(`profiles/${profile}/activate`, {});
    for (const [index, name] of ['screen', 'camera', 'online'].entries()) {
        await api(`profiles/${profile}/controls`, { control: `keys.${index}`, binding: { action: `pl.wnryba.satr/pl.wnryba.satr.${name}`, params: {}, look: {} } });
    }
    await wait(6);
    const picture = JSON.stringify(await api('deck/keys')).match(/[A-Za-z0-9+/=]{500,}/);
    if (!picture) throw new Error('The keys have no picture');
    console.log(`SCREEN deck-hubdeck ${picture[0]}`);
    await api('test/input', { kind: 'keys', index: 0, gesture: 'press' });
    await wait(3);
    console.log('HUBDECK PASSED');
}

main().catch((error) => { console.error(error); process.exit(1); });

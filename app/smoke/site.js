// Stands in for the site: one account, two live streams, every login is approved at once, and sharing the screen is allowed.
// After POST /test/live one more stream is live, and after the next one it is not.
// After POST /test/wait logins wait until POST /test/approve, and after POST /test/expire the next question about one says that it expired.
// After POST /test/revoke the key of the app no longer works, until the next login.
// After POST /test/offer it offers the files of UPDATE_ANDROID and UPDATE_WINDOWS as a new version.
const http = require('node:http');
const fs = require('node:fs');

const updates = { android: process.env.UPDATE_ANDROID, windows: process.env.UPDATE_WINDOWS };
let offered = false;
let login = 'approved';
let revoked = false;
// The site answers at once when this changes.
let extra = false;

const stream = {
    id: 1,
    name: 'Test',
    stream_url: 'ws://' + (process.env.STREAM_HOST || '10.0.2.2') + ':3333/app/test',
    is_active: true,
    owner_display_name: 'Ola',
    owner_color: '#1098ad',
    server_name: 'Test',
    server_icon: 'wihe',
    server_look: { image_url: '/logo-wihe.svg' },
};

const answers = {
    'POST /api/devices/login': {
        deviceCode: 'code', userCode: 'KTPM-RXQD', verificationUrl: 'http://10.0.2.2:4004/tv', verificationUrlComplete: 'http://10.0.2.2:4004/tv?code=KTPM-RXQD', expiresIn: 600, interval: 1,
    },
    'DELETE /api/devices/me': { success: true },
    'GET /api/devices/me': { id: 1, name: 'Ola', username: 'ola', avatarUrl: '', color: '#1098ad', sharing: 'allowed' },
    'GET /api/ome/servers': [{ id: 1, name: 'Test', ip: process.env.STREAM_HOST || '10.0.2.2', port_ws: 3333, port_wss: 0 }],
    'POST /api/streams': { id: 3 },
    'DELETE /api/streams/3': { success: true },
    // The new address after a broken connection.
    'PUT /api/streams/3': { success: true },
    'GET /api/streams': [stream, { ...stream, id: 2, name: 'Drugi', server_icon: 'i1', server_look: { text: 'D1', color: '#c2255c' }, owner_display_name: 'Kuba', owner_color: '#c2410c' }],
    'POST /api/presence': { users: [{ userId: 1, displayName: 'Ola', avatarUrl: '', color: '#1098ad', devices: [{ device: 'web', count: 1 }, { device: 'windows', count: 1 }], streaming: true, game: { name: 'Cyberpunk 2077', since: Date.now() - 4e6 } }, { userId: 2, displayName: 'Kuba', avatarUrl: '', color: '#c2410c', devices: [{ device: 'android', count: 2 }, { device: 'tv', count: 1 }] }] },
    // A program that every Windows has stands in for a game.
    'GET /api/games': [{ key: 'exe:charmap.exe', name: 'Tablica', hidden: false, edited: true }],
    'GET /api/streams/1/viewers': { viewers: [{ userId: 2, displayName: 'Kuba', avatarUrl: '', color: '#c2410c', devices: [{ device: 'android', count: 2 }, { device: 'tv', count: 1 }] }] },
    'GET /api/streams/2/viewers': { viewers: [] },
    'POST /api/ome/token': { token: 'playback' },
};

const listed = () => [...answers['GET /api/streams'], ...(extra ? [{ ...stream, id: 5, name: 'Nowy', owner_display_name: 'Ewa', created_by: 9 }] : [])];

/** Like the site: waits until the live streams are other than the known ones. */
function answerLive(url, response) {
    const known = url.searchParams.get('known');
    const deadline = Date.now() + Number(url.searchParams.get('wait') ?? 0) * 1000;
    const check = () => {
        const ids = listed().map((item) => item.id).join();
        if (known === ids && Date.now() < deadline) return;
        clearInterval(timer);
        response.writeHead(200, { 'Content-Type': 'application/json' });
        response.end(JSON.stringify({ streams: listed().map((item) => ({ id: item.id, name: item.name, owner: item.owner_display_name, own: false })) }));
    };
    const timer = setInterval(check, 500);
    response.on('close', () => clearInterval(timer));
}

http.createServer((request, response) => {
    // Like the site: an app on a TV asks from an address of its own.
    response.setHeader('Access-Control-Allow-Origin', '*');
    response.setHeader('Access-Control-Allow-Headers', 'Authorization, Content-Type');
    response.setHeader('Access-Control-Allow-Methods', 'GET, POST, DELETE');
    if (request.method === 'OPTIONS') return response.writeHead(204).end();
    if (request.url === '/logo-wihe.svg') {
        response.writeHead(200, { 'Content-Type': 'image/svg+xml' });
        return response.end('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><circle cx="5" cy="5" r="5" fill="#b91c1c"/></svg>');
    }
    const state = { '/test/wait': 'pending', '/test/approve': 'approved', '/test/expire': 'expired' }[request.url];
    if (state) {
        login = state;
        return response.end();
    }
    if (request.url === '/test/revoke') {
        revoked = true;
        return response.end();
    }
    if (request.url === '/api/devices/login/token') {
        const status = login;
        if (login === 'expired') login = 'pending';
        if (status === 'approved') revoked = false;
        console.log(request.method, request.url, status);
        response.writeHead(200, { 'Content-Type': 'application/json' });
        return response.end(JSON.stringify(status === 'approved' ? { status, token: 'key' } : { status }));
    }
    if (revoked && request.headers.authorization) return response.writeHead(401).end();
    if (request.url === '/test/live') {
        extra = !extra;
        return response.end();
    }
    if (request.url.startsWith('/api/live')) {
        console.log(request.method, request.url, 200);
        return answerLive(new URL(request.url, 'http://site'), response);
    }
    if (request.url === '/test/offer') {
        offered = true;
        return response.end();
    }
    if (request.url === '/test/sound') {
        response.writeHead(200, { 'Content-Type': 'text/html' });
        return response.end('<h1>Sound</h1><script>const audio = new AudioContext(); const tone = audio.createOscillator(); tone.connect(audio.destination); tone.start(); audio.resume();</script>');
    }
    const file = offered && updates[/^\/download\/(\w+)$/.exec(request.url)?.[1]];
    if (file) {
        console.log(request.method, request.url, 200);
        response.writeHead(200, { 'Content-Length': fs.statSync(file).size });
        return fs.createReadStream(file).pipe(response);
    }
    const apps = Object.entries(updates).filter(([, path]) => offered && path).map(([platform, path]) => ({ platform, version: '99.0.0', size: fs.statSync(path).size }));
    const answer = request.url === '/api/apps' ? apps : `${request.method} ${request.url}` === 'GET /api/streams' ? listed() : answers[`${request.method} ${request.url}`];
    console.log(request.method, request.url, answer ? 200 : 404);
    if (request.url === '/api/streams' && request.method === 'POST') request.setEncoding('utf8').on('data', (body) => console.log('SAVED', body));
    if (request.url === '/api/presence') {
        request.setEncoding('utf8').on('data', (body) => {
            const { game } = JSON.parse(body);
            if (game) console.log('PLAYS', game.key, game.name, game.playedSeconds);
        });
    }
    response.writeHead(answer ? 200 : 404, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify(answer ?? {}));
}).listen(4004);

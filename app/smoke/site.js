// Stands in for the site: one account, two live streams, every login is approved at once, and sharing the screen is allowed.
// After POST /test/offer it offers the files of UPDATE_ANDROID and UPDATE_WINDOWS as a new version.
const http = require('node:http');
const fs = require('node:fs');

const updates = { android: process.env.UPDATE_ANDROID, windows: process.env.UPDATE_WINDOWS };
let offered = false;

const stream = {
    id: 1,
    name: 'Test',
    stream_url: 'ws://' + (process.env.STREAM_HOST || '10.0.2.2') + ':3333/app/test',
    is_active: true,
    owner_display_name: 'Ola',
    owner_color: '#1098ad',
    server_name: 'Test',
    server_icon: 'wihe',
};

const answers = {
    'POST /api/devices/login': {
        deviceCode: 'code', userCode: 'KTPM-RXQD', verificationUrlComplete: 'http://10.0.2.2:4004/tv?code=KTPM-RXQD', expiresIn: 600, interval: 1,
    },
    'POST /api/devices/login/token': { status: 'approved', token: 'key' },
    'GET /api/devices/me': { id: 1, name: 'Ola', username: 'ola', avatarUrl: '', color: '#1098ad', sharing: 'allowed' },
    'GET /api/ome/servers': [{ id: 1, name: 'Test', ip: process.env.STREAM_HOST || '10.0.2.2', port_ws: 3333, port_wss: 0 }],
    'POST /api/streams': { id: 3 },
    'DELETE /api/streams/3': { success: true },
    'GET /api/streams': [stream, { ...stream, id: 2, name: 'Drugi', owner_display_name: 'Kuba', owner_color: '#c2410c' }],
    'POST /api/presence': { users: [{ userId: 1, displayName: 'Ola', avatarUrl: '', color: '#1098ad' }, { userId: 2, displayName: 'Kuba', avatarUrl: '', color: '#c2410c' }] },
    'GET /api/streams/1/viewers': { viewers: [{ userId: 2, displayName: 'Kuba', avatarUrl: '', color: '#c2410c' }] },
    'GET /api/streams/2/viewers': { viewers: [] },
    'POST /api/ome/token': { token: 'playback' },
};

http.createServer((request, response) => {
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
    const answer = request.url === '/api/apps' ? apps : answers[`${request.method} ${request.url}`];
    console.log(request.method, request.url, answer ? 200 : 404);
    response.writeHead(answer ? 200 : 404, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify(answer ?? {}));
}).listen(4004);

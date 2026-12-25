// Stands in for the site: one account, two live streams, and every login is approved at once.
const http = require('node:http');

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
    'GET /api/devices/me': { id: 1, name: 'Ola', username: 'ola', avatarUrl: '', color: '#1098ad' },
    'GET /api/streams': [stream, { ...stream, id: 2, name: 'Drugi', owner_display_name: 'Kuba', owner_color: '#c2410c' }],
    'POST /api/ome/token': { token: 'playback' },
};

http.createServer((request, response) => {
    const answer = answers[`${request.method} ${request.url}`];
    console.log(request.method, request.url, answer ? 200 : 404);
    response.writeHead(answer ? 200 : 404, { 'Content-Type': 'application/json' });
    response.end(JSON.stringify(answer ?? {}));
}).listen(4004);

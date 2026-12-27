// Stands in for OvenMediaEngine where Docker cannot run it, such as on Windows: a browser sends a moving picture and a tone,
// and the messages have the same shape as those of the real server.
// With direction=send it receives instead, and logs what it gets every second.
// Needs "npm install ws playwright-core". BROWSER is the path of the browser, or a channel such as "msedge".
const { chromium } = require('playwright-core');
const { WebSocketServer } = require('ws');

const browser = process.env.BROWSER || 'msedge';

function createOffer(id) {
    const canvas = Object.assign(document.createElement('canvas'), { width: 640, height: 360 });
    const context = canvas.getContext('2d');
    // Small and slow: the test machines have two cores for everything.
    context.scale(.5, .5);
    let frame = 0;
    setInterval(() => {
        frame += 1;
        context.fillStyle = `hsl(${frame * 3} 80% 45%)`;
        context.fillRect(0, 0, 1280, 720);
        context.fillStyle = 'white';
        context.fillRect((frame * 12) % 1280, 200, 160, 320);
    }, 66);
    const audio = new AudioContext();
    const tone = audio.createOscillator();
    const output = audio.createMediaStreamDestination();
    tone.connect(output);
    tone.start();

    const media = new MediaStream([...canvas.captureStream(15).getTracks(), ...output.stream.getTracks()]);
    const peer = new RTCPeerConnection();
    media.getTracks().forEach((track) => peer.addTrack(track, media));
    window.peers = { ...window.peers, [id]: peer };
    const candidates = [];
    return new Promise((resolve) => {
        peer.onicecandidate = ({ candidate }) => {
            // The real server names no sdpMid.
            if (candidate) candidates.push({ candidate: candidate.candidate, sdpMLineIndex: candidate.sdpMLineIndex });
        };
        // The browser finds its own addresses at once, but may take long to report that there are no more.
        setTimeout(() => resolve({
            sdp: { type: 'offer', sdp: peer.localDescription.sdp.replace(/a=(candidate|end-of-candidates).*\r\n/g, '') },
            candidates,
        }), 1500);
        peer.createOffer().then((offer) => peer.setLocalDescription(offer));
    });
}

function createReceiver(id) {
    const peer = new RTCPeerConnection();
    peer.addTransceiver('video', { direction: 'recvonly' });
    peer.addTransceiver('audio', { direction: 'recvonly' });
    window.peers = { ...window.peers, [id]: peer };
    let last = 0;
    setInterval(async () => {
        for (const report of (await peer.getStats()).values()) {
            if (report.type !== 'inbound-rtp' || report.kind !== 'video') continue;
            console.log(`RECEIVED ${report.frameWidth}x${report.frameHeight} ${report.framesDecoded - last} fps ${Math.round(report.bytesReceived / 1000)} kB`);
            last = report.framesDecoded;
        }
    }, 1000);
    peer.ontrack = ({ track, streams }) => {
        if (track.kind !== 'video') return;
        const video = Object.assign(document.createElement('video'), { srcObject: streams[0] ?? new MediaStream([track]), muted: true });
        document.body.append(video);
        video.play();
    };
    const candidates = [];
    return new Promise((resolve) => {
        peer.onicecandidate = ({ candidate }) => {
            if (candidate) candidates.push({ candidate: candidate.candidate, sdpMLineIndex: candidate.sdpMLineIndex });
        };
        setTimeout(() => resolve({
            sdp: { type: 'offer', sdp: peer.localDescription.sdp.replace(/a=(candidate|end-of-candidates).*\r\n/g, '') },
            candidates,
        }), 1500);
        peer.createOffer().then((offer) => peer.setLocalDescription(offer));
    });
}

(async () => {
    const running = await chromium.launch({
        ...(/[\\/]/.test(browser) ? { executablePath: browser } : { channel: browser }),
        args: ['--disable-features=WebRtcHideLocalIpsWithMdns', '--autoplay-policy=no-user-gesture-required'],
    });
    const page = await running.newPage();
    page.on('console', (message) => { if (message.text().startsWith('RECEIVED')) console.log(message.text()); });
    let next = 1;
    new WebSocketServer({ port: 3333 }).on('connection', (socket, request) => {
        const sends = request.url.includes('direction=send');
        const id = next++;
        socket.on('message', async (data) => {
            const message = JSON.parse(data);
            console.log(id, sends ? 'send' : 'watch', message.command);
            if (message.command === 'request_offer') {
                socket.send(JSON.stringify({ command: 'offer', id, peer_id: 0, code: 200, ...(await page.evaluate(sends ? createReceiver : createOffer, id)) }));
            } else if (message.command === 'answer') {
                await page.evaluate(([peer, sdp]) => window.peers[peer].setRemoteDescription(sdp), [id, message.sdp]).catch((error) => console.log(error.message));
            } else if (message.command === 'candidate') {
                for (const candidate of message.candidates) {
                    await page.evaluate(([peer, value]) => window.peers[peer].addIceCandidate(value), [id, candidate]).catch((error) => console.log(error.message));
                }
            }
        });
        socket.on('close', () => page.evaluate((peer) => window.peers?.[peer]?.close(), id));
    });
    console.log('ready');
})();

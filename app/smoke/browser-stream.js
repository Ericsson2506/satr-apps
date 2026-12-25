// Stands in for OvenMediaEngine where Docker cannot run it, such as on Windows: a browser sends a moving picture and a tone,
// and the messages have the same shape as those of the real server.
// Needs "npm install ws playwright-core". BROWSER is the path of the browser, or a channel such as "msedge".
const { chromium } = require('playwright-core');
const { WebSocketServer } = require('ws');

const browser = process.env.BROWSER || 'msedge';

function createOffer(id) {
    const canvas = Object.assign(document.createElement('canvas'), { width: 1280, height: 720 });
    const context = canvas.getContext('2d');
    let frame = 0;
    setInterval(() => {
        frame += 1;
        context.fillStyle = `hsl(${frame * 3} 80% 45%)`;
        context.fillRect(0, 0, 1280, 720);
        context.fillStyle = 'white';
        context.fillRect((frame * 12) % 1280, 200, 160, 320);
    }, 33);
    const audio = new AudioContext();
    const tone = audio.createOscillator();
    const output = audio.createMediaStreamDestination();
    tone.connect(output);
    tone.start();

    const media = new MediaStream([...canvas.captureStream(30).getTracks(), ...output.stream.getTracks()]);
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

(async () => {
    const running = await chromium.launch({
        ...(/[\\/]/.test(browser) ? { executablePath: browser } : { channel: browser }),
        args: ['--disable-features=WebRtcHideLocalIpsWithMdns', '--autoplay-policy=no-user-gesture-required'],
    });
    const page = await running.newPage();
    let next = 1;
    new WebSocketServer({ port: 3333 }).on('connection', (socket) => {
        const id = next++;
        socket.on('message', async (data) => {
            const message = JSON.parse(data);
            console.log(id, message.command);
            if (message.command === 'request_offer') {
                socket.send(JSON.stringify({ command: 'offer', id, peer_id: 0, code: 200, ...(await page.evaluate(createOffer, id)) }));
            } else if (message.command === 'answer') {
                await page.evaluate(([peer, sdp]) => window.peers[peer].setRemoteDescription(sdp), [id, message.sdp]);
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

// Written for Chromium 79, the engine of webOS 6 (2021 TVs).
'use strict';

const CONNECT_TIMEOUT = 20000;
const WATCH_TIME = 20000;
const BACK_KEY = 461;

const $ = (id) => document.getElementById(id);
const video = $('video');
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

let stopCurrent = null;

// ---------- Results ----------

function show(id, name, state, result, details) {
    let row = $(`result-${id}`);
    if (!row) {
        row = document.createElement('tr');
        row.id = `result-${id}`;
        row.append(document.createElement('td'), document.createElement('td'), document.createElement('td'));
        $('results').append(row);
    }
    row.children[0].textContent = name;
    row.children[1].textContent = result;
    row.children[1].className = state;
    row.children[2].textContent = details || '';
}

const text = (error) => (error && error.message) || String(error);

// ---------- What the TV has, without any server ----------

function testCodecs() {
    const receiver = window.RTCRtpReceiver && RTCRtpReceiver.getCapabilities && RTCRtpReceiver.getCapabilities('video');
    const names = receiver ? receiver.codecs.map((codec) => codec.mimeType.replace('video/', '')) : [];
    const codecs = names.filter((name, index) => /^(H26|VP|AV1)/.test(name) && names.indexOf(name) === index);
    const h264 = codecs.includes('H264');
    show('codecs', 'WebRTC: kodeki', h264 ? 'ok' : 'bad', h264 ? 'Jest H264' : 'Brak H264', codecs.join(', ') || 'Telewizor nie podaje listy');

    const mse = Boolean(window.MediaSource && MediaSource.isTypeSupported('video/mp4; codecs="avc1.64002a,mp4a.40.2"'));
    show('mse', 'LL-HLS: kodeki', mse ? 'ok' : 'bad', mse ? 'Jest H264' : 'Brak H264', '');
}

/** Sends a small animation from the app to itself, so it checks WebRTC with no server or network. */
async function testLoopback() {
    const name = 'WebRTC: działanie';
    if (!window.RTCPeerConnection) return show('loopback', name, 'bad', 'Niedostępne', 'Brak RTCPeerConnection');
    show('loopback', name, '', 'Sprawdzam…');

    const canvas = document.createElement('canvas');
    canvas.width = 640;
    canvas.height = 360;
    const paint = canvas.getContext('2d');
    let frame = 0;
    const animation = setInterval(() => {
        paint.fillStyle = `hsl(${(frame += 6) % 360}, 80%, 50%)`;
        paint.fillRect(0, 0, 640, 360);
    }, 33);

    const sender = new RTCPeerConnection();
    const receiver = new RTCPeerConnection();
    const preview = document.createElement('video');
    try {
        sender.onicecandidate = (event) => event.candidate && receiver.addIceCandidate(event.candidate).catch(() => {});
        receiver.onicecandidate = (event) => event.candidate && sender.addIceCandidate(event.candidate).catch(() => {});
        receiver.ontrack = (event) => {
            preview.muted = true;
            preview.srcObject = event.streams[0];
            preview.play().catch(() => {});
        };
        const stream = canvas.captureStream(30);
        stream.getTracks().forEach((track) => sender.addTrack(track, stream));
        await sender.setLocalDescription(await sender.createOffer());
        await receiver.setRemoteDescription(sender.localDescription);
        await receiver.setLocalDescription(await receiver.createAnswer());
        await sender.setRemoteDescription(receiver.localDescription);

        for (let i = 0; i < 20; i++) {
            await wait(500);
            const { framesDecoded } = await readInbound(receiver);
            if (framesDecoded > 15) return show('loopback', name, 'ok', 'Działa', 'Telewizor połączył się sam ze sobą i odebrał obraz');
        }
        show('loopback', name, 'bad', 'Brak obrazu', `Stan połączenia: ${receiver.iceConnectionState}`);
    } catch (error) {
        show('loopback', name, 'bad', 'Błąd', text(error));
    } finally {
        clearInterval(animation);
        sender.close();
        receiver.close();
        preview.srcObject = null;
    }
}

// ---------- The user's stream ----------

function parseLink(value) {
    const match = /^(https?:\/\/[^/]+)\/share\/([\w-]+)\/?$/.exec(value.trim());
    if (!match) throw new Error('Wklej cały link udostępniania, np. https://twoja-strona/share/kod');
    return { site: match[1], token: match[2] };
}

async function callSite(url, method) {
    let res;
    try {
        res = await fetch(url, { method, cache: 'no-store' });
    } catch (error) {
        throw new Error(`Telewizor nie połączył się ze stroną: ${text(error)}`);
    }
    if (res.status === 404) throw new Error('Link wygasł albo jest nieprawidłowy. Utwórz nowy na stronie.');
    if (!res.ok) throw new Error(`Strona odpowiedziała błędem ${res.status}.`);
    return res.json();
}

/** Chromium 79 may lack getVideoPlaybackQuality and has only the older counters. */
function readFrames() {
    if (video.getVideoPlaybackQuality) {
        const quality = video.getVideoPlaybackQuality();
        return { total: quality.totalVideoFrames, dropped: quality.droppedVideoFrames };
    }
    return { total: video.webkitDecodedFrameCount || 0, dropped: video.webkitDroppedFrameCount || 0 };
}

/** Tokens work for one minute, so every test asks for its own. */
async function getAddress(link) {
    const base = `${link.site}/api/public/shares/${link.token}`;
    const info = await callSite(base, 'GET');
    const { token } = await callSite(`${base}/token`, 'POST');
    const address = new URL(info.stream.stream_url);
    address.searchParams.set('t', token);
    return address;
}

async function readInbound(connection) {
    const result = { framesDecoded: 0, packetsLost: 0 };
    (await connection.getStats()).forEach((report) => {
        if (report.type === 'inbound-rtp' && (report.kind || report.mediaType) === 'video') {
            result.framesDecoded = report.framesDecoded || 0;
            result.packetsLost = report.packetsLost || 0;
        }
    });
    return result;
}

function startWebRtc(address, fail) {
    const socket = new WebSocket(address.href);
    let connection = null;
    let closed = false;
    const pending = [];

    const send = (message) => socket.readyState === WebSocket.OPEN && socket.send(JSON.stringify(message));

    socket.onopen = () => send({ command: 'request_offer' });
    socket.onerror = () => !closed && !connection && fail(new Error(`Brak połączenia z ${address.host}. Sprawdź certyfikat i port.`));
    socket.onclose = (event) => !closed && !connection && fail(new Error(`Serwer zamknął połączenie (${event.code}).`));
    socket.onmessage = async (event) => {
        try {
            const message = JSON.parse(event.data);
            if (message.error) throw new Error(`OME: ${message.error}`);
            if (message.command === 'ping') return send({ command: 'pong' });
            if (message.command === 'candidate') {
                const list = message.candidates || [];
                if (connection && connection.remoteDescription) await addCandidates(list);
                else pending.push(...list);
                return;
            }
            if (message.command !== 'offer') return;

            const servers = (message.iceServers || message.ice_servers || []).map((server) => ({
                urls: server.urls,
                username: server.username || server.user_name,
                credential: server.credential,
            }));
            connection = new RTCPeerConnection({ iceServers: servers });
            connection.ontrack = (track) => {
                if (video.srcObject !== track.streams[0]) {
                    video.srcObject = track.streams[0];
                    play();
                }
            };
            connection.onicecandidate = (item) => item.candidate && send({
                id: message.id, peer_id: message.peer_id, command: 'candidate', candidates: [item.candidate],
            });
            connection.oniceconnectionstatechange = () => {
                if (!closed && connection.iceConnectionState === 'failed') fail(new Error('Nie udało się połączyć po ICE. Sprawdź porty UDP w OME.'));
            };
            await connection.setRemoteDescription(message.sdp);
            await addCandidates((message.candidates || []).concat(pending));
            const answer = await connection.createAnswer();
            await connection.setLocalDescription(answer);
            send({ id: message.id, peer_id: message.peer_id, command: 'answer', sdp: answer });
        } catch (error) {
            if (!closed) fail(error);
        }
    };

    // One candidate the engine does not know (such as TCP) must not stop the others.
    const addCandidates = (list) => Promise.all(list.map((item) => connection.addIceCandidate(item).catch(() => {})));

    return {
        async read() {
            const stats = connection ? await readInbound(connection) : { framesDecoded: 0, packetsLost: 0 };
            return { frames: stats.framesDecoded, note: `zgubione pakiety: ${stats.packetsLost}` };
        },
        stop() {
            closed = true;
            socket.close();
            if (connection) connection.close();
            video.srcObject = null;
        },
    };
}

function startHls(address, fail) {
    if (!window.Hls || !Hls.isSupported()) throw new Error('Telewizor nie obsługuje MediaSource.');
    const url = new URL(address.href.replace(/^ws/, 'http'));
    url.pathname = `${url.pathname.replace(/\/$/, '')}/llhls.m3u8`;

    const hls = new Hls({ lowLatencyMode: true });
    hls.on(Hls.Events.MANIFEST_PARSED, play);
    hls.on(Hls.Events.ERROR, (event, data) => {
        if (!data.fatal) return;
        const status = data.response && data.response.code;
        const reasons = {
            401: 'Strona nie przepuszcza jeszcze LL-HLS (401).',
            404: 'OME nie wystawia LL-HLS dla tego streamu (404). Trzeba je włączyć.',
        };
        fail(new Error(reasons[status] || `${data.details}${status ? ` (${status})` : ''}`));
    });
    hls.loadSource(url.href);
    hls.attachMedia(video);

    return {
        async read() {
            return { frames: readFrames().total, note: `opóźnienie: ${(hls.latency || 0).toFixed(1)} s` };
        },
        stop: () => hls.destroy(),
    };
}

function play() {
    video.muted = false;
    video.play().catch(() => {
        video.muted = true;
        video.play().catch(() => {});
    });
}

/** Plays the stream for a while and measures how smooth it is. */
async function watch(id, name, link, start) {
    show(id, name, '', 'Sprawdzam…');
    $('stats').textContent = `${name}\nŁączenie…`;
    let failure = null;
    let stopped = false;
    let session = null;
    stopCurrent = () => { stopped = true; };

    const check = () => {
        if (failure) throw failure;
        if (stopped) throw new Error('Przerwano.');
    };

    try {
        const address = await getAddress(link);
        const begin = Date.now();
        session = start(address, (error) => { failure = failure || error; });

        while (video.currentTime === 0 || video.readyState < 2) {
            check();
            if (Date.now() - begin > CONNECT_TIMEOUT) throw new Error('Połączono, ale obraz nie ruszył przez 20 sekund.');
            await wait(100);
        }
        const startup = Date.now() - begin;

        await wait(2000);
        const first = await session.read();
        const firstDropped = readFrames().dropped;
        const from = performance.now();
        const firstTime = video.currentTime;
        let last = first;
        let previousTime = firstTime;
        let stalls = 0;
        let fps = 0;
        while (performance.now() - from < WATCH_TIME) {
            await wait(1000);
            check();
            last = await session.read();
            if (video.currentTime - previousTime < 0.5) stalls++;
            previousTime = video.currentTime;
            fps = (last.frames - first.frames) / ((performance.now() - from) / 1000);
            $('stats').textContent = `${name}\n${video.videoWidth}×${video.videoHeight}, ${fps.toFixed(0)} kl./s\n${last.note}\nPatrz, czy obraz jest płynny, i sprawdź dźwięk.`;
        }

        const dropped = readFrames().dropped - firstDropped;
        const total = last.frames - first.frames;
        const smooth = stalls === 0 && fps >= 20 && dropped <= total * 0.03;
        show(id, name, smooth ? 'ok' : 'warn', smooth ? 'Działa płynnie' : 'Działa, ale nierówno',
            `${video.videoWidth}×${video.videoHeight}, ${fps.toFixed(0)} kl./s, pominięte klatki: ${dropped}, zacięcia: ${stalls}, start: ${(startup / 1000).toFixed(1)} s, ${last.note}${video.muted ? ', bez dźwięku' : ''}`);
    } catch (error) {
        show(id, name, 'bad', stopped ? 'Przerwano' : 'Nie działa', stopped ? '' : text(error));
    } finally {
        if (session) session.stop();
        video.removeAttribute('src');
        video.load();
        stopCurrent = null;
    }
    return stopped;
}

async function run() {
    let link;
    try {
        link = parseLink($('link').value);
    } catch (error) {
        $('message').textContent = text(error);
        $('link').focus();
        return;
    }
    $('message').textContent = '';
    localStorage.setItem('link', $('link').value.trim());

    $('start').disabled = true;
    $('home').hidden = true;
    $('player').hidden = false;
    const stopped = await watch('webrtc', 'Stream: WebRTC', link, startWebRtc);
    if (!stopped) await watch('hls', 'Stream: LL-HLS', link, startHls);
    $('player').hidden = true;
    $('home').hidden = false;
    $('start').disabled = false;
    $('start').focus();
}

// ---------- Remote control ----------

document.addEventListener('keydown', (event) => {
    if (event.keyCode === BACK_KEY || event.key === 'Escape') {
        event.preventDefault();
        if (stopCurrent) stopCurrent();
        else if (window.webOSSystem || window.PalmSystem) window.close();
        return;
    }
    const down = event.key === 'ArrowDown' || (event.key === 'ArrowRight' && document.activeElement !== $('link'));
    if (down) $('start').focus();
    if (event.key === 'ArrowUp' || (event.key === 'ArrowLeft' && document.activeElement === $('start'))) $('link').focus();
    if (event.key === 'Enter' && document.activeElement === $('link')) $('start').focus();
});

$('start').addEventListener('click', run);
$('link').value = window.SHARE_LINK || localStorage.getItem('link') || '';
$('system').textContent = navigator.userAgent;
$('start').focus();
testCodecs();
testLoopback();

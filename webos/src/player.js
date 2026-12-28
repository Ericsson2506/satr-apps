import { ApiError, SignedOutError } from './api.js';
import { retryDelay, signallingUrl, streamKey, withStereo } from './rules.js';

/**
 * Tried in this order. By default the server offers direct connections. "relay" goes through its TCP relay,
 * for networks that block the rest; versions before 0.21 called it "tcp".
 */
// The first is tried twice: the server gives each connection its next port, and one of them may be closed.
const TRANSPORTS = ['', '', 'relay', 'tcp'];
/** For the server to answer. */
const ANSWER_TIMEOUT = 12000;
/** For a way to the server. A good one is found in less than a second. */
const ROUTE_TIMEOUT = 5000;
/** For the picture once there is a way. It starts only with a key frame, which may come rarely. */
const PICTURE_TIMEOUT = 25000;
const LOST_AFTER = 5000;

/** Plays one stream and connects again after every break, until it is stopped. */
export class Player {
    /** onState gets "connecting", "playing", "waiting" or "signedOut", and a text to show. */
    constructor(api, stream, video, onState) {
        this.api = api;
        this.stream = stream;
        this.video = video;
        this.onState = onState;
        this.state = '';
        this.active = false;
        this.attempt = 0;
        this.transport = 0;
        // Grows with each connection, so late events of an old one are ignored.
        this.generation = 0;
        this.onPlaying = () => {
            if (!this.active || !this.video.srcObject) return;
            clearTimeout(this.timer);
            this.attempt = 0;
            this.set('playing');
        };
    }

    start() {
        if (this.active) return;
        this.active = true;
        this.video.addEventListener('playing', this.onPlaying);
        this.connect();
    }

    stop() {
        this.active = false;
        this.video.removeEventListener('playing', this.onPlaying);
        this.close();
    }

    retryNow() {
        if (!this.active || this.state !== 'waiting') return;
        this.attempt = 0;
        this.connect();
    }

    set(state, text = '') {
        this.state = state;
        this.onState(state, text);
    }

    close() {
        this.generation++;
        clearTimeout(this.timer);
        if (this.socket) this.socket.close();
        if (this.peer) this.peer.close();
        this.socket = null;
        this.peer = null;
        this.video.srcObject = null;
    }

    retry(text) {
        this.close();
        this.set('waiting', text);
        this.timer = setTimeout(() => this.connect(), retryDelay(this.attempt++));
    }

    async connect() {
        this.close();
        const generation = this.generation;
        const current = () => this.active && generation === this.generation;
        if (this.state !== 'waiting') this.set('connecting');

        try {
            // A person who shares the screen again after a break gets a new address under the same stream.
            const fresh = (await this.api.liveStreams()).find((stream) => stream.id === this.stream.id);
            if (!current()) return;
            if (!fresh) return this.retry('Ten stream już się skończył.');
            this.stream = fresh;
            const token = await this.api.playbackToken(streamKey(fresh.stream_url));
            if (!current()) return;

            const socket = new WebSocket(signallingUrl(fresh.stream_url, token, TRANSPORTS[this.transport]));
            this.socket = socket;
            this.timer = setTimeout(() => {
                if (current()) this.retry('Serwer streamów nie odpowiada. Próbuję dalej…');
            }, ANSWER_TIMEOUT);
            let opened = false;
            socket.onopen = () => {
                opened = true;
                socket.send(JSON.stringify({ command: 'request_offer' }));
            };
            socket.onclose = () => current() && this.retry(opened ? 'Stream się zatrzymał. Czekam, aż wróci…' : 'Serwer streamów nie odpowiada. Próbuję dalej…');
            socket.onmessage = (event) => this.receive(event.data, socket, current).catch((error) => {
                console.error('Playback failed:', error);
                if (current()) this.retry('Nie udało się odtworzyć streamu. Próbuję ponownie…');
            });
        } catch (error) {
            if (!current()) return;
            if (error instanceof SignedOutError) {
                this.stop();
                return this.set('signedOut', error.message);
            }
            if (!(error instanceof ApiError)) console.error('Playback failed:', error);
            this.retry(error instanceof ApiError ? error.message : 'Serwer streamów nie odpowiada. Próbuję dalej…');
        }
    }

    /** The way to the server did not work. Another is tried at once, and after all of them there is a break. */
    tryNextRoute() {
        this.transport = (this.transport + 1) % TRANSPORTS.length;
        if (this.transport === 0) return this.retry('Nie ma połączenia z serwerem streamów. Próbuję dalej…');
        this.connect();
    }

    async receive(data, socket, current) {
        if (!current()) return;
        const message = JSON.parse(data);
        if (message.command === 'ping') return socket.send(JSON.stringify({ command: 'pong' }));
        if (message.error) return this.retry('Stream jeszcze nie nadaje. Czekam, aż ruszy…');
        if (message.command === 'offer') await this.answer(message, socket, current);
    }

    async answer(offer, socket, current) {
        const iceServers = (offer.ice_servers || []).map((server) => ({
            urls: server.urls, username: server.user_name || server.username, credential: server.credential,
        }));
        const peer = new RTCPeerConnection({ iceServers, iceTransportPolicy: iceServers.length ? 'relay' : 'all' });
        this.peer = peer;
        const send = (message) => current() && socket.readyState === WebSocket.OPEN
            && socket.send(JSON.stringify({ id: offer.id, peer_id: offer.peer_id, ...message }));

        peer.onicecandidate = ({ candidate }) => candidate && candidate.candidate && send({ command: 'candidate', candidates: [candidate] });
        peer.ontrack = ({ streams }) => {
            if (!current() || this.video.srcObject === streams[0]) return;
            this.video.srcObject = streams[0];
            this.play();
        };
        peer.oniceconnectionstatechange = () => {
            if (!current()) return;
            const state = peer.iceConnectionState;
            if (state === 'failed') {
                if (this.state !== 'playing') return this.tryNextRoute();
                this.retry('Połączenie się zerwało. Łączę ponownie…');
            } else if (state === 'disconnected') {
                // Short breaks often end by themselves.
                clearTimeout(this.timer);
                this.timer = setTimeout(() => current() && this.retry('Połączenie się zerwało. Łączę ponownie…'), LOST_AFTER);
            } else if (state === 'connected' || state === 'completed') {
                clearTimeout(this.timer);
                if (this.state === 'playing') return;
                this.timer = setTimeout(() => current() && this.retry('Serwer nie przysyła obrazu. Łączę ponownie…'), PICTURE_TIMEOUT);
            }
        };

        clearTimeout(this.timer);
        this.timer = setTimeout(() => current() && this.tryNextRoute(), ROUTE_TIMEOUT);

        await peer.setRemoteDescription(offer.sdp);
        const answer = await peer.createAnswer();
        const local = { type: answer.type, sdp: withStereo(answer.sdp) };
        await peer.setLocalDescription(local);
        send({ command: 'answer', sdp: local });
        // One candidate the engine does not know must not stop the others.
        for (const candidate of offer.candidates || []) {
            if (!current()) return;
            await peer.addIceCandidate({ sdpMLineIndex: 0, ...candidate }).catch((error) => console.warn('Candidate refused:', error));
        }
    }

    play() {
        this.video.play().catch(() => {
            // Another picture may have taken its place. If not, the timer tries again.
        });
    }
}

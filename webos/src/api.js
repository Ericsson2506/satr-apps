const TIMEOUT = 12000;

/** An error with a message ready to show. */
export class ApiError extends Error {}

/** The key of this TV no longer works: it was signed out on the site, or the account is gone. */
export class SignedOutError extends ApiError {}

export class Api {
    constructor(server, key = '') {
        this.server = server;
        this.key = key;
    }

    /** Photos have addresses without the site, such as /uploads/avatars/1.webp. */
    resolve(address) {
        return address ? new URL(address, this.server).href : '';
    }

    async send(method, path, body) {
        const headers = {};
        if (this.key) headers.Authorization = `Bearer ${this.key}`;
        if (body) headers['Content-Type'] = 'application/json';
        const stop = new AbortController();
        const timer = setTimeout(() => stop.abort(), TIMEOUT);
        try {
            let response;
            try {
                // A redirect would mean the login page of the site, not an answer.
                response = await fetch(this.server + path, {
                    method, headers, body: body && JSON.stringify(body), cache: 'no-store', credentials: 'omit', redirect: 'error', signal: stop.signal,
                });
            } catch (error) {
                throw new ApiError('Brak połączenia ze stroną. Sprawdź internet w telewizorze.');
            }
            if (response.status === 401) throw new SignedOutError('Telewizor został wylogowany.');
            if (response.status === 403) throw new ApiError('Nie masz dostępu do tego streamu.');
            if (response.status === 429) throw new ApiError('Za dużo prób logowania naraz. Spróbuj za kilka minut.');
            if (!response.ok) throw new ApiError(`Strona odpowiedziała błędem ${response.status}. Spróbuj ponownie za chwilę.`);
            try {
                return await response.json();
            } catch (error) {
                throw new ApiError('Strona odpowiedziała w nieznany sposób. Może trwać aktualizacja.');
            }
        } finally {
            clearTimeout(timer);
        }
    }

    startLogin(name) {
        return this.send('POST', '/api/devices/login', { name });
    }

    finishLogin(deviceCode) {
        return this.send('POST', '/api/devices/login/token', { deviceCode });
    }

    account() {
        return this.send('GET', '/api/devices/me');
    }

    signOut() {
        return this.send('DELETE', '/api/devices/me');
    }

    async liveStreams() {
        return (await this.send('GET', '/api/streams')).filter((stream) => stream.is_active);
    }

    async playbackToken(streamName) {
        return (await this.send('POST', '/api/ome/token', { streamName, mode: 'playback' })).token;
    }

    /** Says that this TV is on and what it plays. Returns everyone who is online. */
    async presence(clientId, viewedStreamIds) {
        return (await this.send('POST', '/api/presence', { clientId, viewedStreamIds })).users;
    }

    async viewers(id) {
        return (await this.send('GET', `/api/streams/${id}/viewers`)).viewers;
    }

    /** The version of the TV app on the site, or an empty text. */
    async offeredVersion() {
        const app = (await this.send('GET', '/api/apps')).find((item) => item.platform === 'webos');
        return (app && app.version) || '';
    }
}

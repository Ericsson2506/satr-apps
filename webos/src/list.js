import { SignedOutError } from './api.js';
import { avatar, h, icons, logo, peopleCount, serverIcon } from './view.js';

const REFRESH_EVERY = 5000;
/** The last chosen stream, so coming back from it leaves the focus there. */
let chosen = 0;

export const ownerOf = (stream) => ({ name: stream.owner_display_name, photo: stream.owner_avatar_url, color: stream.owner_color });

export function listScreen(app) {
    const online = h('span', { class: 'online' });
    const account = h('button', { class: 'account', 'aria-label': 'Konto', onclick: () => app.open('account') });
    const message = h('p', { class: 'message', role: 'alert' });
    const streams = h('div', { class: 'streams' });
    const element = h('main', { class: 'list' },
        h('header', {}, logo(), online, account),
        h('h1', {}, 'Na żywo'),
        message,
        streams,
    );

    let shown = null;
    let timer = null;
    let open = true;
    let running = false;

    function showAccount() {
        account.textContent = '';
        account.append(avatar(app.api, app.account ? { name: app.account.name, photo: app.account.avatarUrl, color: app.account.color } : { name: ' ' }));
    }

    function showOnline() {
        online.textContent = '';
        if (app.online.length) online.append(icons.people(), `${peopleCount(app.online.length)} online`);
    }

    function show(live) {
        const next = JSON.stringify(live.map((stream) => [stream.id, stream.name, ownerOf(stream), stream.server_look]));
        if (next === shown) return;
        const first = shown === null;
        shown = next;

        const focused = document.activeElement;
        const wasOnStream = streams.contains(focused);
        const focusedId = wasOnStream ? Number(focused.dataset.id) : 0;
        streams.textContent = '';
        for (const stream of live) {
            streams.append(h('button', {
                class: 'stream', 'data-id': stream.id, onclick: () => {
                    chosen = stream.id;
                    app.open('watch', { streams: live, id: stream.id });
                },
            },
            avatar(app.api, ownerOf(stream)),
            h('span', { class: 'names' }, h('span', { class: 'name' }, stream.name), h('span', { class: 'owner' }, stream.owner_display_name || '')),
            serverIcon(app.api, stream)));
        }
        if (!live.length) {
            streams.append(h('p', { class: 'empty' }, 'Nikt teraz nie nadaje. Streamy pojawią się tu same.'));
        }
        // New buttons replaced the old ones, also the one that had the focus.
        if (first || wasOnStream) {
            const target = streams.querySelector(`[data-id="${first ? chosen : focusedId}"]`) || streams.querySelector('button') || account;
            target.focus();
        }
    }

    async function refresh() {
        try {
            const [live] = await Promise.all([
                app.api.liveStreams(),
                app.account || app.api.account().then((me) => { app.account = me; }),
            ]);
            if (!open) return;
            message.textContent = '';
            showAccount();
            show(live);
        } catch (error) {
            if (!open) return;
            if (error instanceof SignedOutError) return app.signedOut(error.message);
            message.textContent = error.message;
        }
        if (running) timer = setTimeout(refresh, REFRESH_EVERY);
    }

    showAccount();
    showOnline();
    const pause = () => {
        running = false;
        clearTimeout(timer);
    };
    return {
        element,
        online: showOnline,
        resume() {
            pause();
            running = true;
            refresh();
        },
        pause,
        close() {
            open = false;
            pause();
        },
    };
}

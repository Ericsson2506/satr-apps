import { ownerOf } from './list.js';
import { Player } from './player.js';
import { avatar, h, icons, serverIcon, watchedBy } from './view.js';

const BAR_TIME = 5000;
const REFRESH_EVERY = 10000;
const MAX_FACES = 6;

/** One stream on the whole screen. Left and right change it, like channels. */
export function watchScreen(app, { streams, id }) {
    let list = streams;
    let current = list.find((stream) => stream.id === id);
    let player = null;
    let barTimer = null;
    let refreshTimer = null;
    let visible = false;

    const video = h('video', { autoplay: true, playsinline: true });
    const title = h('div', { class: 'title' });
    const viewers = h('div', { class: 'viewers' });
    const previous = h('button', { class: 'round', 'aria-label': 'Poprzedni stream', tabindex: '-1', onclick: () => change(-1) }, icons.left());
    const next = h('button', { class: 'round', 'aria-label': 'Następny stream', tabindex: '-1', onclick: () => change(1) }, icons.right());
    const bar = h('div', { class: 'bar' }, title, viewers, previous, next);
    const status = h('div', { class: 'status', role: 'status' });
    const element = h('section', { class: 'watch' }, video, status, bar);

    function showBar() {
        bar.classList.add('shown');
        element.classList.remove('idle');
        clearTimeout(barTimer);
        // A still picture on the screen is bad for OLED, so the bar always goes away.
        barTimer = setTimeout(hideBar, BAR_TIME);
    }

    function hideBar() {
        clearTimeout(barTimer);
        bar.classList.remove('shown');
        element.classList.add('idle');
    }

    function showTitle() {
        title.textContent = '';
        title.append(
            avatar(app.api, ownerOf(current)),
            h('span', { class: 'names' }, h('span', { class: 'name' }, current.name), h('span', { class: 'owner' }, current.owner_display_name || '')),
            serverIcon(app.api, current),
        );
        previous.hidden = next.hidden = list.length < 2;
    }

    function showViewers(people) {
        viewers.textContent = '';
        if (!people.length) return;
        viewers.append(
            ...people.slice(0, MAX_FACES).map((person) => avatar(app.api, { name: person.displayName, photo: person.avatarUrl, color: person.color })),
            h('span', {}, watchedBy(people.length)),
        );
    }

    function showState(state, text) {
        if (state === 'signedOut') return app.signedOut(text);
        status.textContent = '';
        element.classList.toggle('playing', state === 'playing');
        if (state === 'playing') return;
        status.append(h('span', { class: 'spinner' }), h('p', {}, state === 'connecting' ? 'Łączę…' : text));
    }

    function play() {
        if (player) player.stop();
        player = new Player(app.api, current, video, showState);
        player.start();
        app.watched = [current.id];
        app.sendPresence();
    }

    function change(step) {
        if (list.length < 2) return showBar();
        const at = list.findIndex((stream) => stream.id === current.id);
        // The stream may have left the list. Then the order starts from its ends.
        current = list[at === -1 ? (step > 0 ? 0 : list.length - 1) : (at + step + list.length) % list.length];
        showTitle();
        showViewers([]);
        showBar();
        play();
        refresh();
    }

    async function refresh() {
        clearTimeout(refreshTimer);
        const { id: asked } = current;
        const [live, people] = await Promise.all([
            app.api.liveStreams().catch(() => null),
            app.api.viewers(asked).catch(() => null),
        ]);
        if (!visible || asked !== current.id) return;
        if (live) {
            list = live;
            current = live.find((stream) => stream.id === asked) || current;
            showTitle();
        }
        if (people) showViewers(people);
        clearTimeout(refreshTimer);
        refreshTimer = setTimeout(refresh, REFRESH_EVERY);
    }

    function stop() {
        visible = false;
        clearTimeout(refreshTimer);
        clearTimeout(barTimer);
        if (player) player.stop();
        player = null;
    }

    element.onmousemove = showBar;
    video.onclick = () => (bar.classList.contains('shown') ? hideBar() : showBar());
    showTitle();

    return {
        element,
        key(key, repeated) {
            if (key === 'back') app.open('list');
            else if (key === 'up' || key === 'down') showBar();
            else if (repeated) return true;
            else if (key === 'left' || key === 'channelDown') change(-1);
            else if (key === 'right' || key === 'channelUp') change(1);
            else if (key === 'ok') {
                player.retryNow();
                if (bar.classList.contains('shown')) hideBar();
                else showBar();
            }
            return true;
        },
        resume() {
            visible = true;
            showBar();
            play();
            refresh();
        },
        pause: stop,
        close: stop,
    };
}

/* global SERVER, VERSION */
import { Api } from './api.js';
import { accountScreen } from './account.js';
import { listScreen } from './list.js';
import { loginScreen } from './login.js';
import { hasUnreadNews, newsScreen } from './news.js';
import { nextBox } from './rules.js';
import { leave } from './tv.js';
import { watchScreen } from './watch.js';

const PRESENCE_EVERY = 10000;
const KEYS = { 37: 'left', 38: 'up', 39: 'right', 40: 'down', 13: 'ok', 461: 'back', 27: 'back', 33: 'channelUp', 34: 'channelDown' };

const root = document.getElementById('app');
const clientId = Array.from(crypto.getRandomValues(new Uint8Array(16)), (byte) => byte.toString(16).padStart(2, '0')).join('');

/** What the screens share. Only one screen is open at a time. */
const app = {
    api: new Api(SERVER, localStorage.getItem('key') || ''),
    version: VERSION,
    account: null,
    online: [],
    watched: [],

    signedIn(key) {
        app.api.key = key;
        localStorage.setItem('key', key);
        app.open('list');
        sendPresence();
    },

    /** Goes back to the login. */
    signedOut(notice = '') {
        app.api.key = '';
        app.account = null;
        app.online = [];
        localStorage.removeItem('key');
        app.open('login', notice);
    },

    open(name, options) {
        if (screen) screen.close();
        root.textContent = '';
        app.watched = [];
        screen = SCREENS[name](app, options);
        root.append(screen.element);
        focusFirst();
        if (!document.hidden && screen.resume) screen.resume();
    },

    leave,
};

const SCREENS = { login: loginScreen, list: listScreen, account: accountScreen, news: newsScreen, watch: watchScreen };
let screen = null;

async function sendPresence() {
    if (!app.api.key || document.hidden) return;
    try {
        app.online = await app.api.presence(clientId, app.watched);
        if (screen.online) screen.online();
    } catch (error) {
        // Nobody has to see that. The list of streams notices when the TV is signed out.
    }
}
app.sendPresence = sendPresence;
setInterval(sendPresence, PRESENCE_EVERY);

// ---------- Remote control ----------

const buttons = () => Array.from(root.querySelectorAll('button'));

function focusFirst() {
    const first = root.querySelector('[data-first]') || buttons()[0];
    if (first) first.focus();
}

function moveFocus(direction) {
    const focused = document.activeElement;
    const all = buttons();
    if (!all.includes(focused)) return focusFirst();
    const others = all.filter((button) => button !== focused);
    const next = nextBox(focused.getBoundingClientRect(), others.map((button) => button.getBoundingClientRect()), direction);
    if (next === -1) return;
    others[next].focus({ preventScroll: true });
    others[next].scrollIntoView({ block: 'center', behavior: 'smooth' });
}

document.addEventListener('keydown', (event) => {
    const key = KEYS[event.keyCode];
    if (!key) return;
    if (screen.key && screen.key(key, event.repeat)) return event.preventDefault();
    // The button that has the focus gets it.
    if (key === 'ok') return;
    event.preventDefault();
    if (key === 'back') leave();
    else if (!key.startsWith('channel')) moveFocus(key);
});

// The pointer of the Magic Remote chooses like the arrows do.
document.addEventListener('mouseover', (event) => {
    const button = event.target.closest && event.target.closest('button');
    if (button) button.focus({ preventScroll: true });
});

document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
        if (screen.pause) screen.pause();
    } else {
        if (screen.resume) screen.resume();
        sendPresence();
    }
});

const updated = hasUnreadNews(VERSION);
if (app.api.key) {
    app.open(updated ? 'news' : 'list');
    sendPresence();
} else {
    app.open('login');
}

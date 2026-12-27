/* global NEWS */
import { qrCode } from './qr.js';
import { isNewer } from './rules.js';
import { h } from './view.js';

const SEEN = 'seenVersion';

/** Whether this is the first start after an update. A new app has nothing to tell. */
export function hasUnreadNews(version) {
    const seen = localStorage.getItem(SEEN);
    if (!seen) localStorage.setItem(SEEN, version);
    return Boolean(seen) && unread(seen, version).length > 0;
}

const unread = (seen, version) => NEWS.filter((item) => isNewer(item.version, seen) && !isNewer(item.version, version));

/** What is new since the last read version, or in all of them. */
export function newsScreen(app) {
    const recent = unread(localStorage.getItem(SEEN) || app.version, app.version);
    localStorage.setItem(SEEN, app.version);
    // More would not fit on the screen.
    const versions = (recent.length ? recent : NEWS).slice(0, 3);
    const element = h('main', { class: 'news' },
        h('div', { class: 'news-text' },
            h('h1', {}, 'Co nowego'),
            versions.map((item) => h('section', {}, h('h2', {}, `Wersja ${item.version}`), h('ul', {}, item.news.map((text) => h('li', {}, text))))),
            h('button', { class: 'button primary', onclick: () => app.open('list') }, 'Gotowe'),
        ),
        h('div', { class: 'news-link' },
            qrCode(`https://github.com/Ericsson2506/satr-apps/releases/tag/v${app.version}`, 'Kod QR do wydania na GitHubie'),
            h('p', {}, 'Zeskanuj, żeby zobaczyć wydanie na GitHubie'),
        ),
    );
    return {
        element,
        key(key) {
            if (key !== 'back') return false;
            app.open('list');
            return true;
        },
        close() {},
    };
}

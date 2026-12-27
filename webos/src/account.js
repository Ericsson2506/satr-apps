import { SignedOutError } from './api.js';
import { isNewer } from './rules.js';
import { avatar, h } from './view.js';

export function accountScreen(app) {
    const account = app.account || {};
    const message = h('p', { class: 'message', role: 'alert' });
    const version = h('p', { class: 'version' }, `Wersja ${app.version}`);
    let open = true;

    const signOut = h('button', {
        class: 'button', onclick: async () => {
            signOut.disabled = true;
            try {
                await app.api.signOut();
            } catch (error) {
                if (!(error instanceof SignedOutError)) {
                    if (!open) return;
                    signOut.disabled = false;
                    signOut.focus();
                    message.textContent = error.message;
                    return;
                }
            }
            app.signedOut();
        },
    }, 'Wyloguj telewizor');

    app.api.offeredVersion().then((offered) => {
        if (offered && isNewer(offered, app.version)) version.textContent = `Wersja ${app.version}. Na stronie jest nowsza: ${offered}.`;
    }).catch(() => undefined);

    const element = h('main', { class: 'account-page' },
        avatar(app.api, { name: account.name, photo: account.avatarUrl, color: account.color }),
        h('h1', {}, account.name || ''),
        h('div', { class: 'row' },
            h('button', { class: 'button primary', 'data-first': true, onclick: () => app.open('list') }, 'Wróć do streamów'),
            h('button', { class: 'button', onclick: () => app.open('news') }, 'Co nowego'),
            signOut,
        ),
        message,
        version,
    );
    return {
        element,
        key(key) {
            if (key !== 'back') return false;
            app.open('list');
            return true;
        },
        close() { open = false; },
    };
}

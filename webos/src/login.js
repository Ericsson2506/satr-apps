import { QRCodeMinimal } from '@liquid-js/qrcode-generator';
import { SignedOutError } from './api.js';
import { readModel } from './tv.js';
import { h, logo } from './view.js';

const TRY_AGAIN = 5000;

function qrCode(text) {
    const code = new QRCodeMinimal(0, 'M');
    code.addData(text);
    code.make();
    const count = code.getModuleCount();
    let path = '';
    for (let row = 0; row < count; row++) {
        for (let column = 0; column < count; column++) if (code.isDark(row, column)) path += `M${column} ${row}h1v1h-1z`;
    }
    const box = h('div', { class: 'qr', role: 'img', 'aria-label': 'Kod QR do logowania' });
    // Phones need an empty margin around the code.
    box.innerHTML = `<svg viewBox="-3 -3 ${count + 6} ${count + 6}" shape-rendering="crispEdges"><path d="${path}"/></svg>`;
    return box;
}

/** Shows a code to confirm on a phone or a computer. A new one takes its place when it expires. */
export function loginScreen(app, notice) {
    const message = h('p', { class: 'message', role: 'alert' }, notice || '');
    const code = h('p', { class: 'code' }, '····-····');
    const address = h('strong', {}, `${new URL(app.api.server).host}/tv`);
    const qr = h('div', { class: 'qr-place' });
    const element = h('main', { class: 'login' },
        h('div', { class: 'login-text' },
            logo(),
            h('h1', {}, 'Zaloguj telewizor'),
            h('ol', {},
                h('li', {}, 'Zeskanuj kod telefonem albo wejdź na ', address, '.'),
                h('li', {}, 'Sprawdź, czy strona pokazuje ten sam kod:', code),
                h('li', {}, 'Potwierdź logowanie. Telewizor przejdzie dalej sam.'),
            ),
            message,
        ),
        qr,
    );

    let timer = null;
    // Grows when the screen stops waiting, so late answers are ignored.
    let run = 0;

    async function start() {
        const own = ++run;
        const later = (action, delay) => { timer = setTimeout(() => own === run && action(), delay); };
        try {
            const model = await readModel();
            const login = await app.api.startLogin(model ? `Telewizor LG ${model}` : 'Telewizor LG');
            if (own !== run) return;
            const expires = Date.now() + login.expiresIn * 1000;
            qr.textContent = '';
            qr.append(qrCode(login.verificationUrlComplete));
            code.textContent = login.userCode;
            address.textContent = login.verificationUrl.replace(/^https?:\/\//, '');
            message.textContent = notice || '';

            const check = async () => {
                try {
                    const answer = await app.api.finishLogin(login.deviceCode);
                    if (own !== run) return;
                    if (answer.status === 'approved') return app.signedIn(answer.token);
                    if (answer.status !== 'pending') return start();
                } catch (error) {
                    // A short break in the network is no reason to start over.
                    if (own !== run) return;
                    if (Date.now() > expires) return start();
                }
                later(check, login.interval * 1000);
            };
            later(check, login.interval * 1000);
        } catch (error) {
            if (own !== run) return;
            message.textContent = error instanceof SignedOutError ? 'Strona nie pozwala się zalogować.' : error.message;
            later(start, TRY_AGAIN);
        }
    }

    const stop = () => {
        run++;
        clearTimeout(timer);
    };
    return { element, resume: start, pause: stop, close: stop };
}

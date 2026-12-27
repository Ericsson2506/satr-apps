// What needs no screen and no network, so the tests can check it in Node.js.

/** The name OvenMediaEngine knows the stream by. */
export function streamKey(url) {
    const parts = new URL(url).pathname.split('/').filter(Boolean);
    return parts.length ? parts[parts.length - 1] : '';
}

/** The address with the parameters OvenMediaEngine needs to let the viewer in. */
export function signallingUrl(streamUrl, token, transport) {
    const url = new URL(streamUrl);
    if (transport) url.searchParams.set('transport', transport);
    url.searchParams.set('t', token);
    return url.href;
}

/** How many milliseconds to wait before the next attempt. */
export const retryDelay = (attempt) => Math.min(2000 * 2 ** Math.min(attempt, 3), 15000);

/** Without this the TV would play a stereo stream in mono. */
export function withStereo(sdp) {
    const opus = /a=rtpmap:(\d+) opus\/48000/i.exec(sdp);
    if (!opus) return sdp;
    return sdp.replace(new RegExp(`a=fmtp:${opus[1]} ([^\r\n]*)`), (line, parameters) =>
        /(^|;)\s*stereo=/.test(parameters) ? line : `${line};stereo=1`);
}

/** Black or white, whichever is easier to read on the color. */
export function textOn(color) {
    const [r, g, b] = [1, 3, 5].map((at) => {
        const part = parseInt(color.slice(at, at + 2), 16) / 255;
        return part <= .04045 ? part / 12.92 : ((part + .055) / 1.055) ** 2.4;
    });
    const luminance = .2126 * r + .7152 * g + .0722 * b;
    return 1.05 / (luminance + .05) >= (luminance + .05) / .05 ? '#ffffff' : '#000000';
}

export const isColor = (value) => /^#[0-9a-f]{6}$/i.test(value || '');

export function isNewer(latest, installed) {
    const [a, b] = [latest, installed].map((version) => version.split('.').map(Number));
    const changed = a.findIndex((part, index) => part !== b[index]);
    return changed !== -1 && a[changed] > b[changed];
}

/** Which of the boxes to go to from the first one. Prefers those in the same row or column. Returns -1 when there is none. */
export function nextBox(from, boxes, direction) {
    const sideways = direction === 'left' || direction === 'right';
    const forward = direction === 'right' || direction === 'down' ? 1 : -1;
    const middle = (box, across) => (across ? box.left + box.width / 2 : box.top + box.height / 2);
    let best = -1;
    let bestDistance = Infinity;
    boxes.forEach((box, index) => {
        const ahead = (middle(box, sideways) - middle(from, sideways)) * forward;
        const aside = Math.abs(middle(box, !sideways) - middle(from, !sideways));
        // To the side only within the row.
        if (ahead < 2 || (sideways && aside > from.height / 2 + box.height / 2)) return;
        const distance = sideways ? ahead + aside * 2 : ahead * 4 + aside;
        if (distance < bestDistance) [best, bestDistance] = [index, distance];
    });
    return best;
}

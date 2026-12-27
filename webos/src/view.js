import { isColor, textOn } from './rules.js';

/** Creates an element: h('button', { class: 'x', onclick }, 'Text', child). */
export function h(tag, props, ...children) {
    const element = document.createElement(tag);
    for (const [name, value] of Object.entries(props || {})) {
        if (value === undefined || value === null || value === false) continue;
        if (name.startsWith('on')) element[name] = value;
        else if (name === 'style') Object.assign(element.style, value);
        else element.setAttribute(name, value === true ? '' : value);
    }
    element.append(...children.flat().filter((child) => child !== null && child !== undefined && child !== false));
    return element;
}

const svg = (viewBox, content, className) => {
    const box = h('span', { class: `icon ${className || ''}`, 'aria-hidden': 'true' });
    box.innerHTML = `<svg viewBox="${viewBox}" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${content}</svg>`;
    return box;
};

/** The logo of the site. */
export const logo = () => svg('470.5 -50.4 83 50.4', '<path fill="currentColor" stroke="none" d="m485.23-50.4h-14.69l12.82 39.67 7.2-22.61zm54.65 0-10.59 32.47-5.9 17.93h13.75l16.35-50.4zm-20.74 0h-13.1l-10.66 32.18L489.77 0h12.38l10.08-30.67 5.33 16.99 6.77-20.02z"/>', 'logo');

export const icons = {
    people: () => svg('0 0 24 24', '<circle cx="9" cy="7" r="4"/><path d="M3 21v-2a4 4 0 0 1 4-4h4a4 4 0 0 1 4 4v2M16 3.1a4 4 0 0 1 0 7.8M21 21v-2a4 4 0 0 0-3-3.9"/>'),
    server: () => svg('0 0 24 24', '<rect x="3" y="4" width="18" height="7" rx="2"/><rect x="3" y="13" width="18" height="7" rx="2"/><path d="M7 7.5v.01M7 16.5v.01"/>'),
    oracle: () => svg('0 0 24 24', '<rect x="4" y="7" width="16" height="10" rx="5"/>'),
    left: () => svg('0 0 24 24', '<path d="M15 6l-6 6 6 6"/>'),
    right: () => svg('0 0 24 24', '<path d="M9 6l6 6-6 6"/>'),
};

/** A photo framed in the color of the person, which also fills its transparent parts, or their letter on it. */
export function avatar(api, { name, photo, color }) {
    const background = isColor(color) ? color : '#6741d9';
    const letter = (Array.from((name || '').trim())[0] || '?').toUpperCase();
    const box = h('span', { class: 'avatar', 'aria-hidden': 'true', style: { background, color: textOn(background) } }, letter);
    if (photo) {
        const image = h('img', { src: api.resolve(photo), alt: '', style: { background } });
        image.onerror = () => image.remove();
        box.append(image);
    }
    return box;
}

/** The icon of the server a stream goes through, the same as on the site. */
export function serverIcon(api, stream) {
    const look = stream.server_look || {};
    const color = isColor(look.color) ? look.color : '#495057';
    const box = h('span', { class: 'server', title: stream.server_name || '' });
    if (look.image_url) {
        const image = h('img', { src: api.resolve(look.image_url), alt: '' });
        image.onerror = () => image.replaceWith(icons.server());
        box.append(image);
        return box;
    }
    Object.assign(box.style, { background: color, color: textOn(color) });
    if (look.symbol === 'oracle') box.append(icons.oracle());
    else if (!look.symbol && look.text) box.append(look.text);
    else box.append(icons.server());
    return box;
}

const isFew = (count) => count % 10 >= 2 && count % 10 <= 4 && (count % 100 < 12 || count % 100 > 14);

/** "1 osoba", "2 osoby", "5 osób". */
export const peopleCount = (count) => `${count} ${count === 1 ? 'osoba' : isFew(count) ? 'osoby' : 'osób'}`;

export const watchedBy = (count) => `${isFew(count) ? 'Oglądają' : 'Ogląda'} ${peopleCount(count)}`;

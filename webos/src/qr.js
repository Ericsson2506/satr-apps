import { QRCodeMinimal } from '@liquid-js/qrcode-generator';
import { h } from './view.js';

export function qrCode(text, label) {
    const code = new QRCodeMinimal(0, 'M');
    code.addData(text);
    code.make();
    const count = code.getModuleCount();
    let path = '';
    for (let row = 0; row < count; row++) {
        for (let column = 0; column < count; column++) if (code.isDark(row, column)) path += `M${column} ${row}h1v1h-1z`;
    }
    const box = h('div', { class: 'qr', role: 'img', 'aria-label': label });
    // Phones need an empty margin around the code.
    box.innerHTML = `<svg viewBox="-3 -3 ${count + 6} ${count + 6}" shape-rendering="crispEdges"><path d="${path}"/></svg>`;
    return box;
}

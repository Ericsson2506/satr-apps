// Stands in for OpenDeck: starts its plugin with three buttons, presses the one for the screen, and after a while once more.
// Usage: node opendeck.js <program of the plugin>. Needs the "ws" package.
const { spawn } = require('node:child_process');
const { WebSocketServer } = require('ws');

const wait = (seconds) => new Promise((resolve) => setTimeout(resolve, seconds * 1000));
const images = {};
let pictures = 0;
const server = new WebSocketServer({ host: '127.0.0.1', port: 4009 });

server.on('connection', async (socket) => {
    const send = (event, name) => socket.send(JSON.stringify({ event, context: name, action: `pl.wnryba.satr.${name}`, device: 'd', payload: { controller: 'Keypad', settings: {} } }));
    socket.on('message', (text) => {
        const { event, context, uuid, payload } = JSON.parse(text);
        if (event !== 'setImage') return console.log(event, uuid ?? context);
        const image = payload.image.split(',')[1];
        images[context] ??= new Set();
        images[context].add(image);
        console.log(`SCREEN deck-${++pictures}-${context} ${image}`);
    });
    for (const name of ['screen', 'camera', 'online']) send('willAppear', name);
    await wait(2);
    send('keyDown', 'screen');
    await wait(14);
    send('keyDown', 'screen');
    await wait(5);
    // Ready, connecting, live.
    console.log(images.screen?.size >= 3 ? 'DECK PASSED' : 'DECK FAILED');
    socket.close();
    await wait(2);
    console.log(plugin.exitCode === 0 ? 'DECK CLOSED' : 'DECK STAYED OPEN');
    process.exit();
});

const plugin = spawn(process.argv[2], ['-port', '4009', '-pluginUUID', 'pl.wnryba.satr', '-registerEvent', 'registerPlugin', '-info', '{}'], { stdio: 'inherit' });

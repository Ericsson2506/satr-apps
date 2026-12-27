import assert from 'node:assert/strict';
import { test } from 'node:test';
import { isNewer, nextBox, retryDelay, signallingUrl, streamKey, textOn, withStereo } from '../src/rules.js';

test('the address of the server gets the key and the way to connect', () => {
    assert.equal(streamKey('wss://ome.example:3334/app/cam?x=1'), 'cam');
    assert.equal(signallingUrl('wss://ome.example:3334/app/cam', 'a b', ''), 'wss://ome.example:3334/app/cam?t=a+b');
    assert.equal(signallingUrl('ws://ome.example:3333/app/cam?x=1', 'key', 'relay'), 'ws://ome.example:3333/app/cam?x=1&transport=relay&t=key');
});

test('attempts are further and further apart', () => {
    assert.deepEqual([0, 1, 2, 3, 9].map(retryDelay), [2000, 4000, 8000, 15000, 15000]);
});

test('the sound stays in stereo', () => {
    const sdp = 'a=rtpmap:102 OPUS/48000/2\r\na=fmtp:102 useinbandfec=1\r\n';
    assert.equal(withStereo(sdp), 'a=rtpmap:102 OPUS/48000/2\r\na=fmtp:102 useinbandfec=1;stereo=1\r\n');
    assert.equal(withStereo(withStereo(sdp)), withStereo(sdp));
    assert.equal(withStereo('v=0\r\n'), 'v=0\r\n');
});

test('letters are readable on every color', () => {
    assert.deepEqual(['#1098ad', '#c2255c', '#ffffff', '#000000'].map(textOn), ['#000000', '#ffffff', '#000000', '#ffffff']);
});

test('only a higher version is newer', () => {
    assert.deepEqual([isNewer('0.10.0', '0.9.0'), isNewer('0.9.0', '0.9.0'), isNewer('0.8.9', '0.9.0')], [true, false, false]);
});

test('arrows go to the nearest button in their direction', () => {
    const box = (left, top, width = 100, height = 50) => ({ left, top, width, height });
    // The account in the corner, and two rows of streams.
    const [account, a, b, c, d] = [box(900, 0, 50), box(0, 100, 450), box(500, 100, 450), box(0, 200, 450), box(500, 200, 450)];
    assert.equal(nextBox(a, [account, b, c, d], 'right'), 1);
    assert.equal(nextBox(a, [account, b, c, d], 'down'), 2);
    assert.equal(nextBox(a, [account, b, c, d], 'up'), 0);
    assert.equal(nextBox(d, [account, a, b, c], 'up'), 2);
    assert.equal(nextBox(a, [account, b, c, d], 'left'), -1);
    assert.equal(nextBox(account, [a, b, c, d], 'down'), 1);
});

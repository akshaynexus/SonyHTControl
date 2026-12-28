import assert from 'node:assert/strict';
import {test} from 'node:test';
import {EventEmitter} from 'node:events';
import dgram from 'node:dgram';
import {SonyHTClient} from 'sony-ht-control';

test('SSDP verifies sender addresses once, deduplicates identities and closes the socket', async t => {
    const socket = new EventEmitter();
    socket.close = t.mock.fn();
    const response = Buffer.from('HTTP/1.1 200 OK\r\nLOCATION: http://example.com/\r\nST: urn:schemas-sony-com:service:ScalarWebAPI:1\r\n\r\n');
    socket.send = (request, port, group) => {
        assert.match(request, /M-SEARCH/);
        assert.equal(port, 1900);
        assert.equal(group, '239.255.255.250');
        socket.emit('message', Buffer.from('HTTP/1.1 200 OK\r\nST: other'), {address: '192.0.2.3'});
        for (const address of ['192.0.2.1', '192.0.2.1', '192.0.2.2'])
            socket.emit('message', response, {address});
    };
    t.mock.method(dgram, 'createSocket', () => socket);
    const seen = [];
    t.mock.method(SonyHTClient.prototype, 'identify', async function () {
        seen.push(this.address);
        return {htId: 'den', target: this.address};
    });
    assert.deepEqual(await SonyHTClient.discover({timeoutMs: 10}), [{htId: 'den', target: '192.0.2.1:10000'}]);
    assert.deepEqual(seen, ['192.0.2.1:10000', '192.0.2.2:10000']);
    assert.equal(socket.close.mock.callCount(), 1);
});

function setup(t) {
    const sockets = [];
    const original = globalThis.WebSocket;
    globalThis.WebSocket = class {
        sent = [];
        constructor(url) {
            this.url = url;
            sockets.push(this);
        }
        send(data) { this.sent.push(JSON.parse(data)); }
        close() { this.closed = true; this.onclose(); }
    };
    t.after(() => { globalThis.WebSocket = original; });
    const client = new SonyHTClient('192.0.2.10');
    return {client, sockets};
}

test('live updates select advertised events and release all services on break', {timeout: 2000}, async t => {
    const {client, sockets} = setup(t);
    let volume = 16;
    t.mock.method(client, 'read', async () => ({volume}));
    const results = [];
    for await (const state of client.updates({pollIntervalMs: 60000})) {
        results.push(state.volume);
        if (results.length === 2)
            break;
        assert.equal(sockets.length, 3);
        const audio = sockets.find(s => s.url.endsWith('/sony/audio'));
        audio.onopen();
        assert.deepEqual(audio.sent[0].params, [{enabled: [], disabled: []}]);
        const entry = {name: 'notifyVolumeInformation', version: '1.1'};
        const result = [{enabled: [entry], disabled: [entry, {name: 'notifyPowerStatus', version: '1.0'}]}];
        audio.onmessage({data: JSON.stringify({id: 1, result})});
        assert.deepEqual(audio.sent[1].params, [{enabled: [entry], disabled: []}]);
        volume = 22;
        audio.onmessage({data: new TextEncoder().encode(JSON.stringify({method: entry.name})).buffer});
    }
    assert.deepEqual(results, [16, 22]);
    assert.ok(sockets.every(s => s.closed));
});

test('polling skips unchanged values, abort stops an idle reader', {timeout: 2000}, async t => {
    const {client, sockets} = setup(t);
    const controller = new AbortController();
    let reads = 0;
    t.mock.method(client, 'read', async () => ({volume: ++reads < 3 ? 1 : 2}));
    const stream = client.updates({pollIntervalMs: 100, signal: controller.signal});
    assert.equal((await stream.next()).value.volume, 1);
    assert.equal((await stream.next()).value.volume, 2);
    const waiting = stream.next();
    controller.abort();
    await assert.rejects(waiting, {name: 'AbortError'});
    assert.ok(sockets.every(s => s.closed));
});

test('a failed read terminates updates and closes all sockets', async t => {
    const {client, sockets} = setup(t);
    t.mock.method(client, 'read', async () => { throw new Error('offline'); });
    await assert.rejects(client.updates().next(), /offline/);
    assert.ok(sockets.every(s => s.closed));
});

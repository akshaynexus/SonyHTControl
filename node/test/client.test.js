import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {once} from 'node:events';
import {test} from 'node:test';
import {SonyHTClient, SonyHTError} from 'sony-ht-control';
import {SonyHTProtocol} from 'sony-ht-control/core';

async function speaker(t, respond) {
    const calls = [];
    const server = createServer(async (req, res) => {
        assert.equal(req.method, 'POST');
        assert.equal(req.headers['content-type'], 'application/json');
        let body = '';
        for await (const chunk of req)
            body += chunk;
        const packet = JSON.parse(body);
        calls.push({path: req.url, ...packet});
        res.end(JSON.stringify({id: packet.id, ...respond(packet.method)}));
    });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    t.after(() => server.close());
    return {calls, client: new SonyHTClient('127.0.0.1:' + server.address().port)};
}

test('validates addresses and arguments before network use', async () => {
    for (const bad of ['test', 'a@10.0.0.5', '300.0.0.1', '127.1', '010.0.0.1', '10.1.0.1:65536', '10.1.0.1:0', '10.1.0.1:1:1'])
        assert.throws(() => new SonyHTClient(bad));
    const client = new SonyHTClient('192.0.2.1');
    assert.equal(client.address, '192.0.2.1:10000');
    await assert.rejects(client.setSoundMode('invalid'));
    await assert.rejects(client.playback('skip'));
    await assert.rejects(client.setMute('off'), TypeError);
    await assert.rejects(client.setVolume(NaN), TypeError);
    await assert.rejects(client.read({signal: AbortSignal.abort()}), {name: 'AbortError'});
});

test('identification, settings, playback and disabled actions over HTTP', async t => {
    const results = {
        getInterfaceInformation: [{modelName: 'HT-A9', serverName: 'Den'}],
        getSystemInformation: [{wirelessMacAddr: '00:00:00:00:00:00', serialNumber: 'SN1'}],
        getVolumeInformation: [[{volume: 23, mute: 'off', maxVolume: 60}]],
        getPowerStatus: [{status: 'active'}],
        getSoundSettings: [[
            {target: 'soundField', currentValue: 'cinemaStudio', candidate: [{value: 'cinemaStudio'}]},
            {target: 'rearspeakerLevel', currentValue: '7'},
            {target: 'nightMode', currentValue: 'on', isAvailable: false},
        ]],
        getPlayingContentInfo: [[{source: 'cast', title: 'Track', content: {thumbnailUrl: 'http://other.test/art'}}]],
        getAvailablePlaybackFunction: [[{functions: [
            {function: 'prev', isAvailable: true}, {function: 'pause', isAvailable: false},
        ]}]],
    };
    const {client, calls} = await speaker(t, method => ({result: results[method]}));
    const device = await client.identify();
    assert.equal(device.htId, 'sn1');
    assert.equal(device.displayName, 'Den');
    assert.equal(device.target, client.address);
    const state = await client.read();
    assert.equal(state.volume, 23);
    assert.equal(state.maxVolume, 60);
    assert.equal(state.muted, false);
    assert.equal(state.rear, 7);
    assert.equal(state.nightMode, null);
    assert.equal(state.soundMode, 'cinema');
    assert.deepEqual(state.soundModes, ['cinema']);
    assert.equal(state.playback.title, 'Track');
    assert.equal(state.playback.thumbnail, null);
    assert.deepEqual(state.playback.actions, ['previous']);
    assert.equal(new Set(calls.map(call => call.id)).size, 7);
});

test('commands clamp values and use the matching Sony service and version', async t => {
    const {client, calls} = await speaker(t, () => ({result: []}));
    assert.equal(await client.setVolume(102), 100);
    await client.adjustVolume(2);
    await client.setMute(true);
    await client.setPower(false);
    await client.setRearLevel(13);
    await client.setSubwooferLevel(-1);
    await client.setAvSync(66);
    await client.setImmersiveAe(true);
    await client.setVoiceMode(false);
    await client.setNightMode(true);
    await client.setSoundMode('cinema');
    for (const action of ['pause', 'play', 'previous', 'next'])
        await client.playback(action);
    assert.deepEqual(calls.slice(0, 4).map(c => c.params[0]), [
        {output: '', volume: '100'}, {output: '', volume: '+2'}, {output: '', mute: 'on'}, {status: 'standby'},
    ]);
    assert.equal(calls[3].path, '/sony/system');
    assert.deepEqual(calls.slice(4, 11).map(c => {
        assert.equal(c.method, 'setSoundSettings');
        assert.equal(c.path, '/sony/audio');
        const {target, value} = c.params[0].settings[0];
        return [target, value];
    }), [['rearspeakerLevel', '12'], ['subwooferLevel', '0'], ['avSyncMs', '75'],
        ['soundEnhancer', 'on'], ['voice', 'off'], ['nightMode', 'on'], ['soundField', 'cinemaStudio']]);
    assert.deepEqual(calls.slice(11).map(c => {
        assert.equal(c.path, '/sony/avContent');
        return [c.method, c.version];
    }), [['pausePlayingContent', '1.1'], ['setPlayContent', '1.2'],
        ['setPlayPreviousContent', '1.0'], ['setPlayNextContent', '1.0']]);
    assert.deepEqual(calls[12].params, [{resume: true}]);
});

test('standby permits absent volume and active speakers preserve errors', async t => {
    let status = 'standby';
    const {client, calls} = await speaker(t, method => {
        if (method === 'getPowerStatus')
            return {result: [{status}]};
        return {error: [12, 'Unavailable']};
    });
    assert.equal((await client.read()).volume, null);
    assert.equal(calls.length, 3);
    status = 'active';
    await assert.rejects(client.read(), e => e instanceof SonyHTError && e.method === 'getVolumeInformation' && e.code === 12);
});

test('portable transport preserves options and rejects missing results', async () => {
    const options = {cancellable: {}, timeoutMs: 300};
    const protocol = new SonyHTProtocol(async (url, packet, received) => {
        assert.equal(received, options);
        assert.equal(url, 'http://192.0.2.1:10000/sony/audio');
        assert.equal(packet.params[0].volume, '42');
        return {};
    });
    await assert.rejects(protocol.setVolume('192.0.2.1', 10000, 42, options), SonyHTError);
});

test('playback reports precise milliseconds, zero position and available scans', async t => {
    const item = {durationSec: 123.456, positionMsec: 0, positionSec: 10};
    const functions = ['fwdScan', 'bwdScan', 'stop'].map(name => ({function: name, isAvailable: true}));
    const {client} = await speaker(t, method => ({result: {
        getVolumeInformation: [[{volume: 5}]],
        getPlayingContentInfo: [[item]],
        getAvailablePlaybackFunction: [[{functions}]],
    }[method] ?? []}));
    const {playback} = await client.read();
    assert.equal(playback.durationMs, 123456);
    assert.equal(playback.positionMs, 0);
    assert.deepEqual(playback.actions, ['stop', 'scanForward', 'scanBackward']);
    Object.assign(item, {durationSec: 0, positionMsec: -1, positionSec: true});
    const missing = await client.read();
    assert.equal(missing.playback.durationMs, null);
    assert.equal(missing.playback.positionMs, null);
});

test('seek, stop and scans send Sony commands, invalid positions are rejected locally', async t => {
    const {client, calls} = await speaker(t, () => ({result: []}));
    for (const bad of [-1, NaN, 0.1, 2147483648])
        await assert.rejects(client.seek(bad), RangeError);
    await client.seek(62123);
    for (const action of ['stop', 'scanForward', 'scanBackward'])
        await client.playback(action);
    assert.deepEqual(calls.map(c => [c.method, c.version, c.params]), [
        ['setPlayContent', '1.2', [{positionMsec: 62123}]],
        ['stopPlayingContent', '1.1', [{}]],
        ['scanPlayingContent', '1.0', [{direction: 'fwd'}]],
        ['scanPlayingContent', '1.0', [{direction: 'bwd'}]],
    ]);
});

test('an optional sender can fill missing timing and handle explicit AirPlay rejections only', async t => {
    let source = 'extInput:airPlay';
    let rejected = 0;
    const {client: direct, calls} = await speaker(t, method => {
        if (method === 'setPlayContent' && rejected)
            return {error: [rejected, 'rejected']};
        return {result: {
            getInterfaceInformation: [{modelName: 'HT-A9'}],
            getSystemInformation: [{serialNumber: 'TEST'}],
            getPlayingContentInfo: [[{source}]],
            getVolumeInformation: [[{volume: 15}]],
        }[method] ?? []};
    });
    const senderCalls = [];
    const airPlaySender = {
        async timing() { return {positionMs: 4000, durationMs: 8000}; },
        async play(device) { senderCalls.push(device.htId); return true; },
        async seek(device, ms) { senderCalls.push(ms); return true; },
    };
    const client = new SonyHTClient(direct.address, {airPlaySender});
    await client.playback('play');
    await client.seek(0);
    assert.equal(calls.length, 2);
    assert.deepEqual(senderCalls, []);
    assert.equal((await client.read()).playback.positionMs, 4000);
    assert.equal((await direct.read()).playback.positionMs, null);
    rejected = 3;
    await assert.rejects(direct.playback('play'), {code: 3});
    await client.playback('play');
    await client.seek(1200);
    rejected = 7;
    await assert.rejects(client.playback('play'), {code: 7});
    rejected = 3;
    source = 'extInput:hdmi';
    await assert.rejects(client.seek(5000), {code: 3});
    assert.deepEqual(senderCalls, ['test', 1200]);
});

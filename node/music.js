import {execFile} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {promisify} from 'node:util';
import {validatePosition} from './core.js';

const execute = promisify(execFile);
const script = fileURLToPath(new URL('../swift/Sources/SonyHTControlMusic/Music.applescript', import.meta.url));

async function request(device, action, position, {signal} = {}) {
    if (process.platform !== 'darwin' || !/^[a-f0-9]{2}(:[a-f0-9]{2}){5}$/i.test(device.mac))
        return 'offline';
    const {stdout} = await execute('/usr/bin/osascript', [script, device.mac, action, String(position)],
        {signal, timeout: 10000});
    const reply = stdout.trim();
    if (reply === 'range')
        throw new RangeError('Choose a position within the current track');
    if (reply === 'failed')
        throw new Error('Music did not confirm the playback command');
    return reply;
}

// Opt-in. The same script as Swift verifies the active receiver inside Music.
export class MusicAirPlaySender {
    async timing(device, options) {
        const value = await request(device, 'timing', 0, options);
        if (!/^\d+\|\d+$/.test(value))
            return null;
        const [durationMs, positionMs] = value.split('|').map(Number);
        return {durationMs, positionMs};
    }

    async play(device, options) {
        return await request(device, 'play', 0, options) === 'ok';
    }

    async seek(device, positionMs, options) {
        validatePosition(positionMs);
        return await request(device, 'seek', positionMs, options) === 'ok';
    }
}

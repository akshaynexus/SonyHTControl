import {SonyHTError, SonyHTProtocol, endpoint, SONGPAL_TIMEOUT_MS, validatePosition} from './core.js';
import {discover} from './discovery.js';
import {updates} from './events.js';

export {SonyHTError} from './core.js';

function duration(value, min = 1) {
    if (!Number.isInteger(value) || value < min || value > 2147483647)
        throw new RangeError(`Expected an interval between ${min} and 2147483647 ms`);
    return value;
}

async function post(url, payload, signal, timeoutMs) {
    const deadline = AbortSignal.timeout(timeoutMs);
    const response = await fetch(url, {
        method: 'POST',
        headers: {'content-type': 'application/json'},
        body: JSON.stringify(payload),
        redirect: 'error',
        signal: signal ? AbortSignal.any([signal, deadline]) : deadline,
    });
    if (!response.ok) {
        await response.body?.cancel();
        throw new Error(`HTTP ${response.status} from ${url}`);
    }
    return response.json();
}

export class SonyHTClient {
    #protocol;
    #ip;
    #port;
    #sender;

    constructor(address, {timeoutMs = SONGPAL_TIMEOUT_MS, airPlaySender} = {}) {
        this.#sender = airPlaySender;
        if (typeof address !== 'string')
            throw new TypeError('Expected an IPv4 address with an optional port');
        const [ip, port, ...rest] = address.trim().split(':');
        if (rest.length)
            throw new TypeError('Invalid speaker address');
        const target = endpoint(ip, port);
        this.#ip = ip;
        this.#port = Number(target.split(':')[1]);
        duration(timeoutMs);
        this.#protocol = new SonyHTProtocol((url, payload, {signal}) => post(url, payload, signal, timeoutMs));
    }

    get address() {
        return endpoint(this.#ip, this.#port);
    }

    static discover({timeoutMs = 5000, signal} = {}) {
        return discover({timeoutMs: duration(timeoutMs), signal},
            (ip, probeSignal) => new SonyHTClient(ip).identify({signal: probeSignal}));
    }

    identify(options) {
        return this.#protocol.inspectDevice(this.#ip, this.#port, options);
    }

    async read({signal, includePlayback = true} = {}) {
        const state = await this.#protocol.fetchState(this.#ip, this.#port, {signal, includePlayback});
        const track = state.playback;
        if (this.#sender && state.source === 'extInput:airPlay' && track &&
            (track.durationMs === null || track.positionMs === null)) {
            try {
                const device = await this.identify({signal});
                const timing = await this.#sender.timing(device, {signal});
                track.durationMs ??= timing?.durationMs ?? null;
                track.positionMs ??= timing?.positionMs ?? null;
            } catch {
                // Local sender metadata is optional. Keep the receiver's state.
                signal?.throwIfAborted();
            }
        }
        return state;
    }

    async #setPlayContent(position, options) {
        try {
            if (position === null)
                return await this.#protocol.playback(this.#ip, this.#port, 'play', options);
            return await this.#protocol.seek(this.#ip, this.#port, position, options);
        } catch (error) {
            if (!(error instanceof SonyHTError) || error.code !== 3 || !this.#sender)
                throw error;
            const device = await this.#airPlayDevice(options);
            if (!device)
                throw error;
            const handled = position === null
                ? await this.#sender.play(device, options)
                : await this.#sender.seek(device, position, options);
            if (!handled)
                throw error;
        }
    }

    async #airPlayDevice(options) {
        const content = await this.#protocol.rpc(this.#ip, this.#port, 'avContent',
            'getPlayingContentInfo', [{}], '1.2', options);
        if (content[0]?.[0]?.source === 'extInput:airPlay')
            return this.identify(options);
        return null;
    }

    async seek(positionMs, options = {}) {
        validatePosition(positionMs);
        return this.#setPlayContent(positionMs, options);
    }

    updates({signal, pollIntervalMs = 5000} = {}) {
        return updates(this, {signal, pollIntervalMs: duration(pollIntervalMs, 100)});
    }

    async setVolume(level, options) {
        if (!Number.isFinite(level))
            throw new TypeError('Expected a finite number');
        return this.#protocol.setVolume(this.#ip, this.#port, level, options);
    }

    async adjustVolume(delta, options) {
        if (!Number.isFinite(delta))
            throw new TypeError('Expected a finite number');
        return this.#protocol.adjustVolume(this.#ip, this.#port, delta, options);
    }

    async setMute(muted, options) {
        if (typeof muted !== 'boolean')
            throw new TypeError('Expected a boolean');
        return this.#protocol.setMute(this.#ip, this.#port, muted, options);
    }

    async setPower(on, options) {
        if (typeof on !== 'boolean')
            throw new TypeError('Expected a boolean');
        return this.#protocol.setPower(this.#ip, this.#port, on, options);
    }

    async setSubwooferLevel(level, options) {
        if (!Number.isFinite(level))
            throw new TypeError('Expected a finite number');
        return this.#protocol.setSubwooferLevel(this.#ip, this.#port, level, options);
    }

    async setRearLevel(level, options) {
        if (!Number.isFinite(level))
            throw new TypeError('Expected a finite number');
        return this.#protocol.setRearLevel(this.#ip, this.#port, level, options);
    }

    async setAvSync(ms, options) {
        if (!Number.isFinite(ms))
            throw new TypeError('Expected a finite number');
        return this.#protocol.setAvSync(this.#ip, this.#port, ms, options);
    }

    async setImmersiveAe(enabled, options) {
        if (typeof enabled !== 'boolean')
            throw new TypeError('Expected a boolean');
        return this.#protocol.setImmersiveAe(this.#ip, this.#port, enabled, options);
    }

    async setNightMode(enabled, options) {
        if (typeof enabled !== 'boolean')
            throw new TypeError('Expected a boolean');
        return this.#protocol.setNightMode(this.#ip, this.#port, enabled, options);
    }

    async setVoiceMode(enabled, options) {
        if (typeof enabled !== 'boolean')
            throw new TypeError('Expected a boolean');
        return this.#protocol.setVoiceMode(this.#ip, this.#port, enabled, options);
    }

    async setSoundMode(mode, options) {
        return this.#protocol.setSoundMode(this.#ip, this.#port, mode, options);
    }

    async playback(action, options = {}) {
        if (action === 'play')
            return this.#setPlayContent(null, options);
        return this.#protocol.playback(this.#ip, this.#port, action, options);
    }
}

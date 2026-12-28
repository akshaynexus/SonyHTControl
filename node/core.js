// Portable ES module. Node and GJS supply their own HTTP transport.
export const DEFAULT_SONGPAL_PORT = 10000;
export const SONGPAL_TIMEOUT_MS = 3500;

export const THEATER_LEVEL_MIN = 0;
export const THEATER_LEVEL_MAX = 12;
export const AV_SYNC_MIN = 0;
export const AV_SYNC_MAX = 300;
export const AV_SYNC_STEP = 25;

const modes = [
    {id: 'auto', songpal: 'auto'},
    {id: 'cinema', songpal: 'cinemaStudio'},
    {id: 'music', songpal: 'music'},
    {id: 'standard', songpal: 'standard'},
];
const SOUND_MODE_BY_ID = new Map(modes.map(mode => [mode.id, mode]));
const SOUND_MODE_BY_SONGPAL = new Map(modes.map(mode => [mode.songpal, mode]));

export function clampVolume(value) {
    if (!Number.isFinite(value))
        return 0;
    return Math.max(0, Math.min(100, Math.round(value)));
}

export function clampTheaterLevel(value) {
    if (!Number.isFinite(value))
        return THEATER_LEVEL_MIN;
    return Math.max(THEATER_LEVEL_MIN, Math.min(THEATER_LEVEL_MAX, Math.round(value)));
}

export function clampAvSync(value) {
    if (!Number.isFinite(value))
        return AV_SYNC_MIN;
    const snapped = Math.round(value / AV_SYNC_STEP) * AV_SYNC_STEP;
    return Math.max(AV_SYNC_MIN, Math.min(AV_SYNC_MAX, snapped));
}

export function endpoint(ip, port = DEFAULT_SONGPAL_PORT) {
    if (typeof ip !== 'string' || ip.split('.').length !== 4 ||
        ip.split('.').some(part => !/^(0|[1-9][0-9]{0,2})$/.test(part) || Number(part) > 255))
        throw new TypeError('Expected an IPv4 address');
    if (!/^[0-9]{1,5}$/.test(String(port)) || Number(port) < 1 || Number(port) > 65535)
        throw new RangeError('Expected a port from 1 to 65535');
    return `${ip}:${Number(port)}`;
}

export class SonyHTError extends Error {
    constructor(message, method, code) {
        super(message);
        this.name = 'SonyHTError';
        this.method = method;
        this.code = code;
    }
}

export function parseSongpalVolume(result) {
    const list = Array.isArray(result?.[0]) ? result[0] : [];
    const entry = list.find(item => item && typeof item.volume === 'number') ?? list[0];
    if (!entry)
        return {volume: null, muted: null, minVolume: 0, maxVolume: 100};

    return {
        volume: typeof entry.volume === 'number' ? clampVolume(entry.volume) : null,
        muted: entry.mute === 'on' ? true : (entry.mute === 'off' ? false : null),
        minVolume: typeof entry.minVolume === 'number' ? entry.minVolume : 0,
        maxVolume: typeof entry.maxVolume === 'number' ? entry.maxVolume : 100,
    };
}

export function parseSongpalSoundSettings(result) {
    const items = Array.isArray(result?.[0]) ? result[0] : [];
    const parsed = {
        soundMode: null,
        immersiveAe: null,
        subwoofer: null,
        rear: null,
        nightMode: null,
        voiceMode: null,
        avSyncMs: null,
        availableTargets: new Set(),
        soundModes: [],
        isSoundModeLocked: false,
    };

    for (const item of items) {
        if (item?.target === 'soundField') {
            parsed.isSoundModeLocked = item.isAvailable === false;
            const candidates = Array.isArray(item.candidate) ? item.candidate : [];
            parsed.soundModes = modes.filter(mode => !candidates.length ||
                candidates.some(c => c?.value === mode.songpal && c.isAvailable !== false)).map(mode => mode.id);
        }
        if (!item?.target || item.isAvailable === false)
            continue;
        parsed.availableTargets.add(item.target);

        const value = String(item.currentValue ?? '').trim();
        switch (item.target) {
        case 'soundField': {
            const mode = SOUND_MODE_BY_SONGPAL.get(value);
            if (mode)
                parsed.soundMode = mode.id;
            break;
        }
        case 'soundEnhancer':
            if (value === 'on' || value === 'off')
                parsed.immersiveAe = value === 'on';
            break;
        case 'subwooferLevel': {
            const level = Number.parseInt(value, 10);
            if (Number.isFinite(level))
                parsed.subwoofer = clampTheaterLevel(level);
            break;
        }
        case 'rearspeakerLevel': {
            const level = Number.parseInt(value, 10);
            if (Number.isFinite(level))
                parsed.rear = clampTheaterLevel(level);
            break;
        }
        case 'nightMode':
            if (value === 'on' || value === 'off')
                parsed.nightMode = value === 'on';
            break;
        case 'voice':
            if (value === 'on' || value === 'off')
                parsed.voiceMode = value === 'on';
            break;
        case 'avSyncMs': {
            const ms = Number.parseInt(value, 10);
            if (Number.isFinite(ms))
                parsed.avSyncMs = clampAvSync(ms);
            break;
        }
        }
    }

    return parsed;
}

export function parseSongpalPower(result) {
    const status = String(result?.[0]?.status ?? '').toLowerCase();
    if (status === 'active')
        return 'awake';
    if (status === 'standby' || status === 'off')
        return 'standby';
    return null;
}

const playbackCommands = new Map([
    ['previous', ['prev', 'setPlayPreviousContent', '1.0']],
    ['next', ['next', 'setPlayNextContent', '1.0']],
    ['pause', ['pause', 'pausePlayingContent', '1.1']],
    ['play', ['playback', 'setPlayContent', '1.2', {resume: true}]],
    ['stop', ['stop', 'stopPlayingContent', '1.1']],
    ['scanForward', ['fwdScan', 'scanPlayingContent', '1.0', {direction: 'fwd'}]],
    ['scanBackward', ['bwdScan', 'scanPlayingContent', '1.0', {direction: 'bwd'}]],
]);

export function validatePosition(ms) {
    if (!Number.isInteger(ms) || ms < 0 || ms > 2147483647)
        throw new RangeError('Expected a position in milliseconds between 0 and 2147483647');
}

function parsePlayback(item, functions, ip) {
    let thumbnail = null;
    if (typeof item.content?.thumbnailUrl === 'string') {
        try {
            const url = new URL(item.content.thumbnailUrl);
            if (['http:', 'https:'].includes(url.protocol) && url.hostname === ip && !url.username && !url.password)
                thumbnail = url.href;
        } catch { /* Ignore malformed artwork. */ }
    }
    const actions = [];
    for (const [action, [name]] of playbackCommands) {
        if (Array.isArray(functions) && functions.some(f => f?.function === name && f.isAvailable === true))
            actions.push(action);
    }
    function milliseconds(field, minimum) {
        for (const [suffix, scale] of [['Msec', 1], ['Sec', 1000]]) {
            const value = item[field + suffix];
            if (Number.isFinite(value) && value * scale >= minimum && value * scale <= 2147483647)
                return Math.round(value * scale);
        }
        return null;
    }
    const text = value => typeof value === 'string' ? value.trim() || null : null;
    return {
        title: text(item.title) ?? text(item.programTitle),
        artist: text(item.artist),
        album: text(item.albumName),
        state: text(item.stateInfo?.state),
        durationMs: milliseconds('duration', 1),
        positionMs: milliseconds('position', 0),
        thumbnail, actions,
    };
}

// post(url, payload, options) returns a decoded JSON response or throws on HTTP failure.
export class SonyHTProtocol {
    constructor(post) {
        this._post = post;
        this._reqId = 1;
    }

    async rpc(ip, port, service, method, params = [], version = '1.0', options = {}) {
        const url = `http://${endpoint(ip, port)}/sony/${service}`;
        const reply = await this._post(url, {method, id: this._reqId++, params, version}, options);
        if (reply?.error) {
            const [code, message] = Array.isArray(reply.error) ? reply.error : [null, String(reply.error)];
            throw new SonyHTError(`${method}: ${message ?? 'Request rejected'}`, method, code);
        }
        if (!Array.isArray(reply?.result))
            throw new SonyHTError(`Invalid response to ${method}`, method);
        return reply.result;
    }

    async inspectDevice(ip, port = DEFAULT_SONGPAL_PORT, options = {}) {
        const target = endpoint(ip, port);
        const [ifaceRes, sysRes] = await Promise.all([
            this.rpc(ip, port, 'system', 'getInterfaceInformation', [], '1.0', options),
            this.rpc(ip, port, 'system', 'getSystemInformation', [], '1.4', options).catch(() => null),
        ]);
        options.signal?.throwIfAborted();
        const iface = ifaceRes[0] ?? {};
        const sys = sysRes?.[0] ?? {};
        const model = (iface.modelName || sys.model || '').trim();
        if (!model && !iface.productCategory && !iface.productName && !iface.serverName?.trim())
            throw new SonyHTError('Not a Sony Audio Control device', 'getInterfaceInformation');

        const mac = [sys.wirelessMacAddr, sys.macAddr].map(v => v?.trim().toLowerCase())
            .find(v => v && v !== '00:00:00:00:00:00') ?? '';
        const serialNumber = (sys.serialNumber || '').trim();
        return {
            htId: (mac || serialNumber || `${model}:${ip}`).toLowerCase(),
            ip, port: Number(port), target,
            model: model || 'Sony Audio System',
            displayName: (iface.serverName || model || 'Sony Home Theater').trim(),
            productCategory: iface.productCategory || 'audio',
            productName: iface.productName || '',
            serialNumber, mac, firmware: sys.version || '', protocol: 'songpal',
        };
    }

    async fetchState(ip, port = DEFAULT_SONGPAL_PORT, options = {}) {
        // Standby can reject volume requests. Keep the original error on an active device.
        const [levels, settings, power] = await Promise.allSettled([
            this.rpc(ip, port, 'audio', 'getVolumeInformation', [{}], '1.1', options),
            this.rpc(ip, port, 'audio', 'getSoundSettings', [{}], '1.1', options),
            this.rpc(ip, port, 'system', 'getPowerStatus', [], '1.1', options),
        ]);
        options.signal?.throwIfAborted();
        const powerState = parseSongpalPower(power.value);
        const volume = parseSongpalVolume(levels.value);
        if (volume.volume === null && powerState !== 'standby')
            throw levels.reason ?? new SonyHTError('Missing volume', 'getVolumeInformation');
        const sound = parseSongpalSoundSettings(settings.value);
        const state = {
            powerState, ...volume, ...sound, availableTargets: [...sound.availableTargets],
            source: null, playback: null,
        };
        if (options.includePlayback && powerState !== 'standby') {
            const [content, functions] = await Promise.all([
                this.rpc(ip, port, 'avContent', 'getPlayingContentInfo', [{}], '1.2', options).catch(() => null),
                this.rpc(ip, port, 'avContent', 'getAvailablePlaybackFunction', [{}], '1.0', options).catch(() => null),
            ]);
            options.signal?.throwIfAborted();
            const item = content?.[0]?.[0];
            if (item) {
                state.source = item.source ?? null;
                state.playback = parsePlayback(item, functions?.[0]?.[0]?.functions, ip);
            }
        }
        return state;
    }

    async playback(ip, port, action, options = {}) {
        const command = playbackCommands.get(action);
        if (!command)
            throw new RangeError(`Unsupported playback action: ${action}`);
        const [, method, version, params = {}] = command;
        await this.rpc(ip, port, 'avContent', method, [{...params}], version, options);
    }

    async seek(ip, port, positionMs, options = {}) {
        validatePosition(positionMs);
        await this.rpc(ip, port, 'avContent', 'setPlayContent', [{positionMsec: positionMs}], '1.2', options);
    }

    async setVolume(ip, port, targetVolume, options = {}) {
        const clamped = clampVolume(targetVolume);
        await this.rpc(ip, port, 'audio', 'setAudioVolume', [{
            output: '',
            volume: String(clamped),
        }], '1.1', options);
        return clamped;
    }

    async adjustVolume(ip, port, delta, options = {}) {
        const step = Math.trunc(delta);
        if (step === 0)
            return;
        const volumeStr = step > 0 ? `+${step}` : `${step}`;
        await this.rpc(ip, port, 'audio', 'setAudioVolume', [{
            output: '',
            volume: volumeStr,
        }], '1.1', options);
    }

    async setMute(ip, port, muted, options = {}) {
        await this.rpc(ip, port, 'audio', 'setAudioMute', [{
            output: '',
            mute: muted ? 'on' : 'off',
        }], '1.1', options);
        return Boolean(muted);
    }

    async setPower(ip, port, active, options = {}) {
        await this.rpc(ip, port, 'system', 'setPowerStatus', [{
            status: active ? 'active' : 'standby',
        }], '1.1', options);
        return active ? 'awake' : 'standby';
    }

    async setSoundSetting(ip, port, target, value, options = {}) {
        await this.rpc(ip, port, 'audio', 'setSoundSettings', [{
            settings: [{
                target,
                value: String(value),
            }],
        }], '1.1', options);
    }

    async setSubwooferLevel(ip, port, level, options = {}) {
        const clamped = clampTheaterLevel(level);
        await this.setSoundSetting(ip, port, 'subwooferLevel', clamped, options);
        return clamped;
    }

    async setRearLevel(ip, port, level, options = {}) {
        const clamped = clampTheaterLevel(level);
        await this.setSoundSetting(ip, port, 'rearspeakerLevel', clamped, options);
        return clamped;
    }

    async setImmersiveAe(ip, port, enabled, options = {}) {
        const val = enabled ? 'on' : 'off';
        await this.setSoundSetting(ip, port, 'soundEnhancer', val, options);
        return Boolean(enabled);
    }

    async setSoundMode(ip, port, modeId, options = {}) {
        const mode = SOUND_MODE_BY_ID.get(modeId);
        if (!mode)
            throw new Error(`Unsupported sound mode: ${modeId}`);
        await this.setSoundSetting(ip, port, 'soundField', mode.songpal, options);
        return mode.id;
    }

    async setNightMode(ip, port, enabled, options = {}) {
        await this.setSoundSetting(ip, port, 'nightMode', enabled ? 'on' : 'off', options);
        return Boolean(enabled);
    }

    async setVoiceMode(ip, port, enabled, options = {}) {
        await this.setSoundSetting(ip, port, 'voice', enabled ? 'on' : 'off', options);
        return Boolean(enabled);
    }

    async setAvSync(ip, port, ms, options = {}) {
        const clamped = clampAvSync(ms);
        await this.setSoundSetting(ip, port, 'avSyncMs', clamped, options);
        return clamped;
    }
}

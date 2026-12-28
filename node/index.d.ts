export type SoundMode = 'auto' | 'cinema' | 'music' | 'standard';
export type PlaybackAction = 'previous' | 'next' | 'pause' | 'play' | 'stop' | 'scanForward' | 'scanBackward';
export interface RequestOptions {
    signal?: AbortSignal;
}
export interface SonyHTDevice {
    htId: string;
    ip: string;
    port: number;
    target: string;
    model: string;
    displayName: string;
    productCategory: string;
    productName: string;
    serialNumber: string;
    mac: string;
    firmware: string;
    protocol: 'songpal';
}
export interface SonyHTState {
    powerState: 'awake' | 'standby' | null;
    volume: number | null;
    maxVolume: number;
    minVolume: number;
    muted: boolean | null;
    subwoofer: number | null;
    rear: number | null;
    immersiveAe: boolean | null;
    soundMode: SoundMode | null;
    soundModes: SoundMode[];
    isSoundModeLocked: boolean;
    nightMode: boolean | null;
    voiceMode: boolean | null;
    avSyncMs: number | null;
    availableTargets: string[];
    source: string | null;
    playback: {
        title: string | null;
        album: string | null;
        artist: string | null;
        state: string | null;
        thumbnail: string | null;
        durationMs: number | null;
        positionMs: number | null;
        actions: PlaybackAction[];
    } | null;
}
export class SonyHTError extends Error {
    method: string;
    code?: number | null;
}
export interface PlaybackTiming {
    durationMs: number;
    positionMs: number;
}
export interface AirPlaySender {
    timing(device: SonyHTDevice, options: RequestOptions): Promise<PlaybackTiming | null>;
    play(device: SonyHTDevice, options: RequestOptions): Promise<boolean>;
    seek(device: SonyHTDevice, positionMs: number, options: RequestOptions): Promise<boolean>;
}
export class SonyHTClient {
    constructor(address: string, options?: {timeoutMs?: number; airPlaySender?: AirPlaySender});
    readonly address: string;
    static discover(options?: RequestOptions & {timeoutMs?: number}): Promise<SonyHTDevice[]>;
    identify(options?: RequestOptions): Promise<SonyHTDevice>;
    read(options?: RequestOptions & {includePlayback?: boolean}): Promise<SonyHTState>;
    updates(options?: RequestOptions & {pollIntervalMs?: number}): AsyncGenerator<SonyHTState, void>;
    setVolume(level: number, options?: RequestOptions): Promise<number>;
    adjustVolume(delta: number, options?: RequestOptions): Promise<void>;
    setMute(muted: boolean, options?: RequestOptions): Promise<boolean>;
    setPower(on: boolean, options?: RequestOptions): Promise<'awake' | 'standby'>;
    setSubwooferLevel(level: number, options?: RequestOptions): Promise<number>;
    setRearLevel(level: number, options?: RequestOptions): Promise<number>;
    setAvSync(ms: number, options?: RequestOptions): Promise<number>;
    setImmersiveAe(enabled: boolean, options?: RequestOptions): Promise<boolean>;
    setNightMode(enabled: boolean, options?: RequestOptions): Promise<boolean>;
    setVoiceMode(enabled: boolean, options?: RequestOptions): Promise<boolean>;
    setSoundMode(mode: SoundMode, options?: RequestOptions): Promise<SoundMode>;
    seek(positionMs: number, options?: RequestOptions): Promise<void>;
    playback(action: PlaybackAction, options?: RequestOptions): Promise<void>;
}

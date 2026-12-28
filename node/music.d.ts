import type {AirPlaySender, PlaybackTiming, RequestOptions, SonyHTDevice} from './index.js';

export class MusicAirPlaySender implements AirPlaySender {
    timing(device: SonyHTDevice, options?: RequestOptions): Promise<PlaybackTiming | null>;
    play(device: SonyHTDevice, options?: RequestOptions): Promise<boolean>;
    seek(device: SonyHTDevice, positionMs: number, options?: RequestOptions): Promise<boolean>;
}

const services = {
    audio: ['notifyVolumeInformation'],
    system: ['notifyPowerStatus', 'notifySettingsUpdate'],
    avContent: ['notifyPlayingContentInfo', 'notifyAvailablePlaybackFunction'],
};

function request(id, enabled) {
    return JSON.stringify({
        id, method: 'switchNotifications', version: '1.0', params: [{enabled, disabled: []}],
    });
}

function subscribe(url, events, changed) {
    let socket;
    let retry;
    let delay = 5000;
    let stopped = false;
    function stop() {
        stopped = true;
        clearTimeout(retry);
        socket.close();
    }
    function connect() {
        socket = new WebSocket(url);
        socket.binaryType = 'arraybuffer';
        socket.onopen = () => socket.send(request(1, []));
        socket.onmessage = ({data}) => {
            if (stopped)
                return;
            let message;
            try {
                message = JSON.parse(typeof data === 'string' ? data : new TextDecoder().decode(data));
            } catch {
                return;
            }
            if (message?.error)
                return stop();
            if (events.includes(message?.method))
                return changed();
            if (message?.id === 1) {
                const offers = message.result?.[0];
                const available = new Map();
                for (const list of [offers?.enabled, offers?.disabled]) {
                    if (!Array.isArray(list))
                        continue;
                    for (const entry of list) {
                        if (events.includes(entry?.name) && typeof entry.version === 'string' && entry.version)
                            available.set(entry.name, {name: entry.name, version: entry.version});
                    }
                }
                if (!available.size)
                    return stop();
                socket.send(request(2, [...available.values()]));
            } else if (message?.id === 2) {
                delay = 5000;
            }
        };
        socket.onclose = () => {
            if (!stopped) {
                retry = setTimeout(connect, delay);
                delay = Math.min(60000, delay * 2);
            }
        };
    }
    connect();
    return stop;
}

// One pending refresh even if several events arrive while a read or consumer is busy.
export async function* updates(client, {pollIntervalMs, signal}) {
    signal?.throwIfAborted();
    let pending = true;
    let wake;
    function changed() {
        pending = true;
        wake?.();
    }
    const stop = [];
    let previous;
    const timer = setInterval(changed, pollIntervalMs);
    function close() {
        clearInterval(timer);
        for (const unsubscribe of stop.splice(0))
            unsubscribe();
        changed();
    }
    signal?.addEventListener('abort', close, {once: true});
    try {
        for (const [service, events] of Object.entries(services))
            stop.push(subscribe(`ws://${client.address}/sony/${service}`, events, changed));
        while (true) {
            if (!pending)
                await new Promise(resolve => { wake = resolve; });
            wake = undefined;
            signal?.throwIfAborted();
            pending = false;
            const state = await client.read({signal});
            const snapshot = JSON.stringify(state);
            if (snapshot !== previous) {
                previous = snapshot;
                yield state;
            }
        }
    } finally {
        signal?.removeEventListener('abort', close);
        close();
    }
}

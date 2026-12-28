import dgram from 'node:dgram';

const target = 'urn:schemas-sony-com:service:ScalarWebAPI:1';
const search = [
    'M-SEARCH * HTTP/1.1', 'HOST: 239.255.255.250:1900', 'MAN: "ssdp:discover"',
    'MX: 2', `ST: ${target}`, '', '',
].join('\r\n');

function isSonyResponse(packet) {
    const [status, ...headers] = packet.toString().split('\r\n\r\n', 1)[0].split('\r\n');
    if (!status.startsWith('HTTP/1.1 200 '))
        return false;
    const service = headers.find(line => /^st:/i.test(line));
    return service?.slice(3).trim().toLowerCase() === target.toLowerCase();
}

// Probe the UDP sender only. A LOCATION header can point to an unrelated host.
export async function discover({timeoutMs, signal}, identify) {
    signal?.throwIfAborted();
    const socket = dgram.createSocket('udp4');
    const probes = new AbortController();
    const hosts = new Set();
    const devices = new Map();
    const onAbort = () => probes.abort(signal.reason);
    signal?.addEventListener('abort', onAbort, {once: true});
    let timer;
    try {
        await new Promise((resolve, reject) => {
            probes.signal.addEventListener('abort', () => reject(probes.signal.reason), {once: true});
            timer = setTimeout(resolve, timeoutMs);
            socket.once('error', reject);
            socket.on('message', (packet, {address}) => {
                if (!isSonyResponse(packet) || hosts.has(address) || probes.signal.aborted)
                    return;
                hosts.add(address);
                identify(address, probes.signal).then(device => {
                    if (!devices.has(device.htId))
                        devices.set(device.htId, device);
                }).catch(() => {}); // Other Sony devices can advertise the same service.
            });
            socket.send(search, 1900, '239.255.255.250');
        });
        return [...devices.values()];
    } finally {
        clearTimeout(timer);
        signal?.removeEventListener('abort', onAbort);
        probes.abort();
        socket.close();
    }
}

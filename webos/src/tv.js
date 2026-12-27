// What only a TV has. In a browser on a computer it does nothing.
const system = () => window.webOSSystem || window.PalmSystem;

/** The model of the TV, to recognize it in the list of devices on the site. */
export function readModel() {
    return new Promise((resolve) => {
        const Bridge = window.WebOSServiceBridge || window.PalmServiceBridge;
        if (!Bridge) return resolve('');
        setTimeout(() => resolve(''), 1500);
        const bridge = new Bridge();
        bridge.onservicecallback = (answer) => {
            try {
                resolve(JSON.parse(answer).modelName || '');
            } catch (error) {
                resolve('');
            }
        };
        bridge.call('luna://com.webos.service.tv.systemproperty/getSystemInfo', '{"keys":["modelName"]}');
    });
}

/** Leaves the app the way this TV does it: newer ones ask first. */
export function leave() {
    const tv = system();
    if (tv && tv.platformBack) tv.platformBack();
    else window.close();
}

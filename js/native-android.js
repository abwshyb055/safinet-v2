/** Native Android lifecycle adapter. Safe no-op in ordinary browsers. */
let listeners = [];
export async function setupNativeAndroid({ onBack, onResume, onNetworkChange } = {}) {
  if (!window.Capacitor?.isNativePlatform?.()) return { native: false };
  try {
    const [{ App }, { Network }] = await Promise.all([
      import('@capacitor/app'), import('@capacitor/network')
    ]);
    listeners.push(await App.addListener('backButton', ({ canGoBack }) => {
      if (typeof onBack === 'function') onBack({ canGoBack });
    }));
    listeners.push(await App.addListener('appStateChange', ({ isActive }) => {
      if (isActive && typeof onResume === 'function') onResume();
    }));
    listeners.push(await Network.addListener('networkStatusChange', status => {
      if (typeof onNetworkChange === 'function') onNetworkChange(status);
    }));
    const status = await Network.getStatus();
    if (typeof onNetworkChange === 'function') onNetworkChange(status);
    return { native: true };
  } catch (error) {
    console.warn('Native Android lifecycle plugins unavailable:', error);
    return { native: false, error };
  }
}
export async function removeNativeAndroidListeners() {
  await Promise.all(listeners.map(item => item.remove?.()));
  listeners = [];
}

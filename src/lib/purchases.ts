import { Platform } from 'react-native';
import Purchases, { LOG_LEVEL, PurchasesPackage } from 'react-native-purchases';

/**
 * Subscriptions through RevenueCat (Google Play Billing). The public SDK key is set in the build as
 * EXPO_PUBLIC_REVENUECAT_ANDROID_KEY (see README). Without it the app works and the paywall says "coming soon".
 */
const KEY = process.env.EXPO_PUBLIC_REVENUECAT_ANDROID_KEY;
export const purchasesEnabled = Platform.OS === 'android' && !!KEY;

let configured = false;

/** Ties purchases to the Supabase user id, which the webhook uses to find the account. */
export async function startPurchases(userId: string) {
  if (!purchasesEnabled) return;
  try {
    if (!configured) {
      Purchases.setLogLevel(LOG_LEVEL.WARN);
      Purchases.configure({ apiKey: KEY!, appUserID: userId });
      configured = true;
    } else {
      await Purchases.logIn(userId);
    }
  } catch {
    // Billing not available on this device: the app keeps working on the free plan.
  }
}

export async function stopPurchases() {
  if (!purchasesEnabled || !configured) return;
  try { await Purchases.logOut(); } catch { /* already anonymous */ }
}

export async function loadPackages(): Promise<PurchasesPackage[]> {
  if (!purchasesEnabled || !configured) return [];
  const offerings = await Purchases.getOfferings();
  return offerings.current?.availablePackages ?? [];
}

/** Returns false when the user cancelled the purchase. */
export async function buyPackage(pkg: PurchasesPackage) {
  try {
    await Purchases.purchasePackage(pkg);
    return true;
  } catch (e) {
    if ((e as { userCancelled?: boolean }).userCancelled) return false;
    throw e;
  }
}

export async function restoreSubscription() {
  if (!purchasesEnabled || !configured) return;
  await Purchases.restorePurchases();
}

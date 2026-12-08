import { useRouter } from 'expo-router';
import { useState } from 'react';
import { Alert, Linking, Text, View } from 'react-native';
import type { PurchasesPackage } from 'react-native-purchases';
import { Button, Card, ErrorText, Icon, Pill, Row, Screen } from '@/components/ui';
import { useI18n } from '@/i18n';
import { myPlan } from '@/lib/api';
import { buyPackage, loadPackages, purchasesEnabled, restoreSubscription } from '@/lib/purchases';
import { colors, fonts, space, type } from '@/lib/theme';
import { errorMessage, useAsync } from '@/lib/useAsync';

const LEGAL = {
  terms: process.env.EXPO_PUBLIC_TERMS_URL ?? 'https://longash.app/terms',
  privacy: process.env.EXPO_PUBLIC_PRIVACY_URL ?? 'https://longash.app/privacy',
};

export default function Paywall() {
  const { t } = useI18n();
  const router = useRouter();
  const plan = useAsync(() => myPlan(), []);
  const packages = useAsync(() => loadPackages(), []);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  /** The webhook can take a few seconds to update the account after a purchase. */
  async function waitForPro() {
    for (let i = 0; i < 8; i++) {
      const p = await myPlan().catch(() => null);
      if (p?.plan === 'pro') return true;
      await new Promise((r) => setTimeout(r, 1500));
    }
    return false;
  }

  async function buy(pkg: PurchasesPackage) {
    setBusy(pkg.identifier);
    setError(null);
    try {
      if (!(await buyPackage(pkg))) return;
      const ok = await waitForPro();
      Alert.alert(t('plan.thanksTitle'), ok ? t('plan.thanksBody') : t('plan.pending'));
      router.back();
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  }

  async function restore() {
    setBusy('restore');
    setError(null);
    try {
      await restoreSubscription();
      const ok = await waitForPro();
      Alert.alert(t('plan.restore'), ok ? t('plan.restored') : t('plan.nothingToRestore'));
      if (ok) router.back();
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  }

  const isPro = plan.data?.plan === 'pro';
  const list = packages.data ?? [];
  const benefits = [t('plan.b1', { n: 100 }), t('plan.b2'), t('plan.b3'), t('plan.b4')];

  return (
    <Screen>
      <View style={{ gap: space.md }}>
        <Row>
          <Text style={type.display} accessibilityRole="header">Long Ash Pro</Text>
          {isPro ? <Pill label={t('plan.active')} tone="success" /> : null}
        </Row>
        <Text style={type.body}>{t('plan.intro')}</Text>

        <Card style={{ gap: space.sm }}>
          {benefits.map((b) => (
            <Row key={b} style={{ alignItems: 'flex-start' }}>
              <Icon name="checkmark-circle" size={20} color={colors.accent} />
              <Text style={[type.body, { flex: 1 }]}>{b}</Text>
            </Row>
          ))}
          <Text style={type.caption}>{t('plan.freeNote', { n: plan.data?.ai_limit ?? 5 })}</Text>
        </Card>

        {plan.data ? (
          <Text style={type.caption}>
            {t('plan.usage', { used: plan.data.ai_used, limit: plan.data.ai_limit, date: new Date(plan.data.resets_at).toLocaleDateString() })}
          </Text>
        ) : null}

        {!isPro && purchasesEnabled && list.length > 0 ? list.map((pkg) => (
          <Button key={pkg.identifier}
            label={`${pkg.packageType === 'ANNUAL' ? t('plan.yearly') : t('plan.monthly')} · ${pkg.product.priceString}`}
            variant={pkg.packageType === 'ANNUAL' ? 'primary' : 'secondary'}
            loading={busy === pkg.identifier} disabled={!!busy} onPress={() => buy(pkg)} />
        )) : null}

        {!isPro && (!purchasesEnabled || (!packages.loading && list.length === 0)) ? <Text style={[type.body, { color: colors.accent, fontFamily: fonts.semibold }]}>{t('plan.soon')}</Text> : null}

        <ErrorText message={error} />

        {purchasesEnabled ? <Button label={t('plan.restore')} variant="ghost" small loading={busy === 'restore'} disabled={!!busy} onPress={restore} /> : null}
        {isPro && plan.data?.via_subscription ? (
          <Button label={t('plan.manage')} variant="ghost" small onPress={() => Linking.openURL('https://play.google.com/store/account/subscriptions')} />
        ) : null}

        <Text style={[type.caption, { textAlign: 'center' }]}>{t('plan.renewal')}</Text>
        <Row style={{ justifyContent: 'center' }}>
          <Text style={[type.caption, { color: colors.accent }]} onPress={() => Linking.openURL(LEGAL.terms)}>{t('settings.terms')}</Text>
          <Text style={type.caption}>·</Text>
          <Text style={[type.caption, { color: colors.accent }]} onPress={() => Linking.openURL(LEGAL.privacy)}>{t('settings.privacy')}</Text>
        </Row>
      </View>
    </Screen>
  );
}

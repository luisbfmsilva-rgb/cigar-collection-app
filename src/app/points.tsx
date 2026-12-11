import { useState } from 'react';
import { Alert, Text, View } from 'react-native';
import { Button, Card, Empty, ErrorText, Loading, Row, Screen, SectionTitle } from '@/components/ui';
import { useI18n } from '@/i18n';
import { myLevel, myPoints, myProUntil, pointHistory, pointRules, redeemReward, rewardShop, Reward } from '@/lib/api';
import { timeAgo } from '@/lib/format';
import { colors, fonts, space, type } from '@/lib/theme';
import { errorMessage, useAsync } from '@/lib/useAsync';

/** Balance, how to earn, what can be redeemed (Pro months, exclusive badges) and the history. */
export default function Points() {
  const { t, locale } = useI18n();
  const balance = useAsync(() => myPoints(), []);
  const level = useAsync(() => myLevel(), []);
  const rules = useAsync(() => pointRules(), []);
  const shop = useAsync(() => rewardShop(), []);
  const history = useAsync(() => pointHistory(), []);
  const proUntil = useAsync(() => myProUntil(), []);
  const [error, setError] = useState<string | null>(null);
  const [busyId, setBusyId] = useState<string | null>(null);

  if (balance.loading && balance.data == null) return <Loading />;
  const bal = balance.data ?? 0;
  const earning = (rules.data ?? []).filter((r) => r.active && r.points > 0);
  const items = (shop.data ?? []).filter((w) => w.active && w.cost_points != null);

  const name = (w: Reward) => (w.kind === 'pro_months' ? t('points.proMonths', { n: w.months ?? 1 }) : (w.badge ? w.badge[`label_${locale}` as 'label_en'] : w.badge_code ?? ''));

  async function redeem(w: Reward) {
    setError(null);
    setBusyId(w.id);
    try {
      await redeemReward(w.id);
      balance.reload(); level.reload(); history.reload(); proUntil.reload(); shop.reload();
      Alert.alert(t('points.redeemed'), name(w));
    } catch (e) {
      const m = errorMessage(e);
      setError(m.includes('NOT_ENOUGH') ? t('points.notEnough') : m.includes('ALREADY_OWNED') ? t('points.owned') : m);
    } finally {
      setBusyId(null);
    }
  }

  return (
    <Screen>
      <View style={{ gap: space.lg }}>
        <Text style={type.display} accessibilityRole="header">{t('points.title')}</Text>
        <Card style={{ gap: 2, alignItems: 'center' }}>
          <Text style={type.caption}>{t('points.balance')}</Text>
          <Text style={{ fontFamily: fonts.bold, fontSize: 40, color: colors.accent }}>{bal}</Text>
          {level.data ? <Text style={type.caption}>{t(`points.level${level.data.level}`)} · {level.data.next_at ? t('points.toNext', { n: Math.max(0, level.data.next_at - level.data.lifetime) }) : t('points.maxLevel')}</Text> : null}
          {proUntil.data ? <Text style={type.caption}>{t('points.proUntil', { date: new Date(proUntil.data).toLocaleDateString() })}</Text> : null}
        </Card>

        {earning.length === 0 && items.length === 0 ? <Text style={type.body}>{t('points.soon')}</Text> : null}

        {earning.length > 0 ? (
          <>
            <SectionTitle title={t('points.earn')} />
            {earning.map((r) => (
              <Row key={r.action} style={{ justifyContent: 'space-between' }}>
                <View style={{ flex: 1 }}>
                  <Text style={type.body}>{r[`label_${locale}` as 'label_en']}</Text>
                  {r.daily_cap ? <Text style={type.caption}>{t('points.perDay', { n: r.daily_cap })}</Text> : null}
                </View>
                <Text style={type.label}>+{r.points}</Text>
              </Row>
            ))}
          </>
        ) : null}

        {items.length > 0 ? (
          <>
            <SectionTitle title={t('points.shop')} />
            {items.map((w) => (
              <Card key={w.id} style={{ gap: space.sm }}>
                <Text style={type.title}>{name(w)}</Text>
                {w.badge ? <Text style={type.caption}>{w.badge[`description_${locale}` as 'description_en']}</Text> : null}
                <Button label={`${t('points.redeem')} · ${w.cost_points}`} small loading={busyId === w.id} disabled={bal < (w.cost_points ?? 0)} onPress={() => redeem(w)} />
              </Card>
            ))}
          </>
        ) : null}
        <ErrorText message={error} />

        <SectionTitle title={t('points.history')} />
        {(history.data ?? []).length === 0 ? <Empty text={t('points.none')} icon="ribbon-outline" /> : (history.data ?? []).map((h) => (
          <Row key={h.id} style={{ justifyContent: 'space-between' }}>
            <View style={{ flex: 1 }}>
              <Text style={type.body}>{t(`points.${h.action === 'redeem' ? 'redeem_' : h.action}`)}</Text>
              <Text style={type.caption}>{timeAgo(h.created_at, t)}</Text>
            </View>
            <Text style={[type.label, { color: h.points < 0 ? colors.textMuted : colors.accent }]}>{h.points > 0 ? '+' : ''}{h.points}</Text>
          </Row>
        ))}
      </View>
    </Screen>
  );
}

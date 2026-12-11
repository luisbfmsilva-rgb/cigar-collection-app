import { formatMoney } from '@/lib/currency';
import { useRouter } from 'expo-router';
import { useState } from 'react';
import { Alert, Pressable, RefreshControl, ScrollView, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { CigarRow } from '@/components/CigarRow';
import { Button, Card, Chip, Empty, Field, IconButton, Loading, Pill, Row, Screen, Segmented } from '@/components/ui';
import { useI18n } from '@/i18n';
import { humidorValue, restDaysLeft } from '@/lib/humidorMath';
import { shareCsv } from '@/lib/humidorCsv';
import { syncAgingReminders, syncReadyReminders } from '@/lib/reminders';
import { allHumidorLots, bovedaPacks, humidorItems, myHumidors, myWishlist, readings } from '@/lib/api';
import { coverage, daysLeft, scheduleBovedaReminders } from '@/lib/boveda';
import { cigarTitle, storedFor, timeAgo } from '@/lib/format';
import { colors, fonts, radius, space, type } from '@/lib/theme';
import type { Humidor, HumidorItem } from '@/lib/types';
import { useAsync } from '@/lib/useAsync';
import { useEffect } from 'react';

type Tab = 'stock' | 'wishlist';

export default function HumidorTab() {
  const { t } = useI18n();
  const router = useRouter();
  const insets = useSafeAreaInsets();
  const humidors = useAsync(() => myHumidors(), []);
  const [picked, setSelected] = useState<string | null>(null);
  const [tab, setTab] = useState<Tab>('stock');
  const list = humidors.data ?? [];
  const current = list.find((h) => h.id === picked) ?? list[0] ?? null;
  const selected = current?.id ?? null;
  const [search, setSearch] = useState('');
  const searching = search.trim().length > 0;

  return (
    <View style={{ flex: 1, backgroundColor: colors.bg, paddingTop: insets.top }}>
      <Row style={{ paddingHorizontal: space.xl, paddingTop: space.md, justifyContent: 'space-between' }}>
        <Text style={type.display} accessibilityRole="header">{t('humidor.title')}</Text>
        <Row gap={space.sm}>
          {current ? <IconButton icon="create-outline" label={t('humidor.editHumidor')} filled onPress={() => router.push({ pathname: '/humidor/new', params: { id: current.id } })} /> : null}
          <IconButton icon="barcode-outline" label={t('explore.scan')} filled onPress={() => router.push({ pathname: '/scan', params: { then: 'humidor', humidorId: selected ?? '' } })} />
        </Row>
      </Row>

      {humidors.loading && !humidors.data ? <Loading /> : (humidors.data ?? []).length === 0 ? (
        <Screen>
          <Empty text={t('humidor.noHumidor')} action={t('humidor.newHumidor')} onAction={() => router.push('/humidor/new')} icon="file-tray-stacked-outline" />
        </Screen>
      ) : (
        <>
          <View style={{ paddingHorizontal: space.xl, paddingTop: space.sm }}>
            <Field value={search} onChangeText={setSearch} placeholder={t('stock.search')} autoCorrect={false} autoCapitalize="none"
              returnKeyType="search" clearButtonMode="while-editing" />
          </View>
          {searching ? <SearchResults query={search} onPick={(id) => { setSearch(''); setSelected(id); setTab('stock'); }} /> : null}
          <ScrollView horizontal showsHorizontalScrollIndicator={false} style={{ flexGrow: 0, display: searching ? 'none' : 'flex' }} contentContainerStyle={{ paddingHorizontal: space.xl, paddingVertical: space.md, gap: space.sm }}>
            {humidors.data!.map((h) => (
              <Pressable key={h.id} onLongPress={() => router.push({ pathname: '/humidor/new', params: { id: h.id } })}>
                <Chip label={h.name} selected={h.id === selected} onPress={() => setSelected(h.id)} />
              </Pressable>
            ))}
            <Chip label="+" onPress={() => router.push('/humidor/new')} />
          </ScrollView>
          {current && !searching ? <HumidorBody humidor={current} tab={tab} setTab={setTab} onReload={humidors.reload} /> : null}
        </>
      )}
    </View>
  );
}

function HumidorBody({ humidor, tab, setTab, onReload }: { humidor: Humidor; tab: Tab; setTab: (t: Tab) => void; onReload: () => void }) {
  const { t, locale } = useI18n();
  const router = useRouter();
  const items = useAsync(() => humidorItems(humidor.id), [humidor.id]);
  const last = useAsync(() => readings(humidor.id, 1), [humidor.id]);
  const packs = useAsync(() => bovedaPacks(humidor.id), [humidor.id]);
  const wishlist = useAsync(() => (tab === 'wishlist' ? myWishlist() : Promise.resolve([])), [tab]);
  const reading = last.data?.[0];
  const total = (items.data ?? []).reduce((n, i) => n + i.quantity, 0);
  const cigarsForBoveda = Math.max(humidor.capacity ?? 0, total);
  const cov = coverage(packs.data ?? [], cigarsForBoveda);
  const due = (packs.data ?? []).filter((p) => daysLeft(p) <= 0).length;
  useEffect(() => {
    if (packs.data) scheduleBovedaReminders(packs.data, t('boveda.notifTitle'), (p) => t('boveda.notifBody', { name: humidor.name, size: p.size_g }));
  }, [packs.data, humidor.name, t]);
  const value = humidorValue(items.data ?? []);
  const [showValue, setShowValue] = useState(false);
  useEffect(() => {
    if (items.data) { syncReadyReminders(t).catch(() => {}); syncAgingReminders(t).catch(() => {}); }
  }, [items.data, t]);
  const money = (n: number) => formatMoney(n, humidor.currency, locale);

  function exportCsv() {
    const run = (kind: 'stock' | 'movements') => shareCsv(humidor, kind).catch(() => Alert.alert(t('common.error'), t('stock.exportFailed')));
    Alert.alert(t('stock.export'), undefined, [
      { text: t('stock.exportStock'), onPress: () => run('stock') },
      { text: t('stock.exportMovements'), onPress: () => run('movements') },
      { text: t('common.cancel'), style: 'cancel' },
    ]);
  }
  const outOfRange = reading?.rh != null && (reading.rh < humidor.target_rh_min || reading.rh > humidor.target_rh_max);

  return (
    <Screen refreshControl={<RefreshControl refreshing={false} onRefresh={() => { items.reload(); last.reload(); onReload(); }} tintColor={colors.accent} />}>
      <View style={{ gap: space.md }}>
        <Card style={{ gap: space.md }}>
          <Row style={{ justifyContent: 'space-between' }}>
            <Text style={type.heading}>{t('humidor.conditions')}</Text>
            {outOfRange ? <Pill label={t('humidor.outOfRange')} tone="warning" /> : <Pill label={t('humidor.manual')} />}
          </Row>
          <Row gap={0} style={{ justifyContent: 'space-between' }}>
            <Metric value={reading?.rh != null ? `${Number(reading.rh)}%` : '–'} label={t('humidor.humidity')} accent={!outOfRange} warn={outOfRange} />
            <Metric value={reading?.temp_c != null ? `${Number(reading.temp_c)}°C` : '–'} label={t('humidor.temperature')} />
            <Metric value={String(total)} label={t('humidor.cigars')} />
          </Row>
          <Row style={{ justifyContent: 'space-between' }}>
            <Text style={[type.caption, { flex: 1 }]}>
              {reading ? t('humidor.lastReading', { when: timeAgo(reading.recorded_at, t) }) : t('humidor.noReading')}
              {'\n'}{t('humidor.target', { min: Number(humidor.target_rh_min), max: Number(humidor.target_rh_max) })}
            </Text>
            <Button label={t('humidor.logReading')} small onPress={() => router.push({ pathname: '/humidor/reading', params: { id: humidor.id } })} />
          </Row>
          <Text style={[type.caption, { fontSize: 11 }]}>{t('humidor.sensorSoon')}</Text>
        </Card>

        <Card style={{ gap: 4 }}>
          <Row style={{ justifyContent: 'space-between' }}>
            <View style={{ flex: 1 }}>
              <Text style={type.caption}>{t('stock.value')}</Text>
              <Text style={{ fontFamily: fonts.bold, fontSize: 24, color: colors.text }} accessibilityLiveRegion="polite">
                {showValue ? money(value.total) : t('stock.hidden')}
              </Text>
            </View>
            <IconButton icon={showValue ? 'eye-off-outline' : 'eye-outline'} label={showValue ? t('stock.hide') : t('stock.show')} filled onPress={() => setShowValue((v) => !v)} />
          </Row>
          {showValue && value.unpriced > 0 ? <Text style={[type.caption, { fontSize: 11 }]}>{t('stock.unpriced', { n: value.unpriced })}</Text> : null}
        </Card>

        <Pressable onPress={() => router.push({ pathname: '/humidor/boveda', params: { id: humidor.id } })} accessibilityRole="button">
          <Card style={{ flexDirection: 'row', alignItems: 'center', gap: space.md }}>
            <View style={{ flex: 1, gap: 2 }}>
              <Text style={type.heading}>Boveda</Text>
              <Text style={type.caption}>
                {(packs.data ?? []).length === 0 ? t('boveda.none') : t('boveda.summary', { count: (packs.data ?? []).reduce((n, p) => n + p.quantity, 0) })}
              </Text>
            </View>
            {due > 0 ? <Pill label={t('boveda.replaceNow')} tone="warning" /> : cov.missing > 0 && cigarsForBoveda > 0 ? <Pill label={t('boveda.addMore', { count: cov.missing })} tone="warning" /> : null}
          </Card>
        </Pressable>

        <Segmented<Tab> value={tab} onChange={setTab} options={[{ value: 'stock', label: t('humidor.stock') }, { value: 'wishlist', label: t('humidor.wishlist') }]} />

        {tab === 'stock' ? (
          <>
            <Button label={t('humidor.addCigar')} icon="add" variant="secondary" small onPress={() => router.push({ pathname: '/humidor/add', params: { humidorId: humidor.id } })} />
            <Row gap={space.sm}>
              <Button label={t('stock.newMovement')} icon="swap-vertical-outline" variant="secondary" small style={{ flex: 1 }}
                onPress={() => router.push({ pathname: '/humidor/movement', params: { humidorId: humidor.id } })} />
              <Button label={t('stock.export')} icon="download-outline" variant="secondary" small style={{ flex: 1 }} onPress={exportCsv} />
            </Row>
            {(items.data ?? []).map((i) => <StockRow key={i.id} item={i} />)}
            {(items.data ?? []).length === 0 && !items.loading ? <Empty text={t('humidor.empty')} /> : null}
          </>
        ) : (
          <>
            {(wishlist.data ?? []).map((c) => <CigarRow key={c.id} cigar={c} onPress={() => router.push(`/cigar/${c.id}`)} />)}
            {(wishlist.data ?? []).length === 0 && !wishlist.loading ? <Empty text={t('humidor.wishlistEmpty')} icon="heart-outline" /> : null}
          </>
        )}
      </View>
    </Screen>
  );
}

const fold = (x: string) => x.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');

/** Search across every humidor: brand, line or vitola; shows which humidor holds each lot. */
function SearchResults({ query, onPick }: { query: string; onPick: (humidorId: string) => void }) {
  const { t } = useI18n();
  const router = useRouter();
  const lots = useAsync(() => allHumidorLots(), []);
  const words = fold(query).split(/\s+/).filter(Boolean);
  const hits = (lots.data ?? []).filter((i) => {
    const hay = fold([i.cigar?.brand?.name, i.cigar?.line, i.cigar?.vitola].filter(Boolean).join(' '));
    return words.every((w) => hay.includes(w));
  });
  const total = hits.reduce((n, i) => n + i.quantity, 0);
  return (
    <ScrollView keyboardShouldPersistTaps="handled" contentContainerStyle={{ padding: space.xl, gap: space.md }}>
      {lots.loading && !lots.data ? <Loading /> : (
        <>
          <Text style={type.caption}>{hits.length === 0 ? t('stock.searchNone') : t('stock.searchCount', { lots: hits.length, total })}</Text>
          {hits.map((i) => (
            <View key={i.id} style={{ gap: 4 }}>
              <StockRow item={i} />
              <Pressable onPress={() => i.humidor && onPick(i.humidor.id)} accessibilityRole="button" style={{ paddingHorizontal: space.sm }}>
                <Text style={[type.caption, { color: colors.accent }]}>{t('stock.inHumidor', { name: i.humidor?.name ?? '—' })}</Text>
              </Pressable>
            </View>
          ))}
        </>
      )}
    </ScrollView>
  );
}

function StockRow({ item }: { item: HumidorItem }) {
  const { t } = useI18n();
  const router = useRouter();
  const left = restDaysLeft(item);
  const ready = left <= 0;
  const name = item.cigar ? cigarTitle({ brand_name: item.cigar.brand?.name, line: item.cigar.line }) : '—';
  return (
    <Pressable onPress={() => router.push({ pathname: '/humidor/item', params: { id: item.id } })} accessibilityRole="button"
      style={({ pressed }) => ({ flexDirection: 'row', alignItems: 'center', gap: space.md, padding: space.md, borderRadius: radius.md, backgroundColor: colors.surface, borderWidth: 1, borderColor: colors.border, opacity: pressed ? 0.85 : 1 })}>
      <View style={{ flex: 1, gap: 2 }}>
        <Text style={[type.label, { fontFamily: fonts.bold, fontSize: 15 }]} numberOfLines={1}>{name}</Text>
        <Text style={type.caption}>{[item.cigar?.vitola, t('humidor.storedFor', { time: storedFor(item.acquired_on, t) })].filter(Boolean).join(' · ')}</Text>
      </View>
      <Pill label={ready ? t('humidor.ready') : t('humidor.restingDays', { days: left })} tone={ready ? 'success' : 'warning'} />
      <Text style={{ fontFamily: fonts.bold, fontSize: 18, color: colors.text, minWidth: 40, textAlign: 'right' }}>×{item.quantity}</Text>
    </Pressable>
  );
}

function Metric({ value, label, accent, warn }: { value: string; label: string; accent?: boolean; warn?: boolean }) {
  return (
    <View style={{ minWidth: 90 }}>
      <Text style={{ fontFamily: fonts.bold, fontSize: 26, color: warn ? colors.danger : accent ? colors.accent : colors.text }}>{value}</Text>
      <Text style={type.caption}>{label}</Text>
    </View>
  );
}


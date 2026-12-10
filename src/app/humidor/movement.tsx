import { useLocalSearchParams, useRouter } from 'expo-router';
import { useState } from 'react';
import { Alert, Text, View } from 'react-native';
import { Button, Chip, ErrorText, Field, Loading, Screen, Segmented, Stepper } from '@/components/ui';
import { useI18n } from '@/i18n';
import { addMovement, deleteMovement, getMovement, humidorItems, updateMovement } from '@/lib/api';
import { cigarTitle, isoDate } from '@/lib/format';
import { restDaysLeft } from '@/lib/humidorMath';
import { supabase } from '@/lib/supabase';
import { space, type } from '@/lib/theme';
import type { HumidorItem } from '@/lib/types';
import { errorMessage, useAsync } from '@/lib/useAsync';

/**
 * Creates or edits a stock movement. Params:
 *  - `id` (edit) + `itemId`;
 *  - `itemId` (new movement for that lot);
 *  - `humidorId` (new movement; the lot is picked on this screen).
 */
export default function MovementScreen() {
  const { id, itemId, humidorId } = useLocalSearchParams<{ id?: string; itemId?: string; humidorId?: string }>();
  const { t } = useI18n();
  const router = useRouter();
  const editing = !!id;
  const existing = useAsync(() => (id ? getMovement(id) : Promise.resolve(null)), [id]);
  const lots = useAsync(async () => {
    if (itemId) {
      const { data, error } = await supabase.from('humidor_items')
        .select('*, cigar:cigars(id, line, vitola, brand:brands(name))').eq('id', itemId).single();
      if (error) throw new Error(error.message);
      return [data as unknown as HumidorItem];
    }
    return humidorId ? humidorItems(humidorId, true) : [];
  }, [itemId, humidorId]);

  const [pickedLot, setPickedLot] = useState<string | null>(null);
  const [kind, setKind] = useState<'in' | 'out'>('out');
  const [qty, setQty] = useState(1);
  const [date, setDate] = useState(isoDate(new Date()));
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const [loadedId, setLoadedId] = useState<string | null>(null);
  if (existing.data && loadedId !== existing.data.id) {
    setLoadedId(existing.data.id);
    setKind(existing.data.kind);
    setQty(existing.data.quantity);
    setDate(existing.data.moved_on);
    setReason(existing.data.reason ?? '');
  }

  if ((editing && existing.loading && !existing.data) || (lots.loading && !lots.data)) return <Loading />;
  const list = lots.data ?? [];
  const lotId = editing ? existing.data?.item_id ?? itemId ?? null : itemId ?? pickedLot ?? (list.length === 1 ? list[0].id : null);
  const lot = list.find((l) => l.id === lotId) ?? null;
  const isInitial = existing.data?.source === 'initial';
  const dateOk = /^\d{4}-\d{2}-\d{2}$/.test(date) && !Number.isNaN(Date.parse(date));
  const lotName = (l: HumidorItem) => cigarTitle({ brand_name: l.cigar?.brand?.name, line: l.cigar?.line ?? '—' });

  async function save() {
    if (!lotId) return;
    setBusy(true);
    setError(null);
    try {
      const body = { kind, quantity: qty, moved_on: date, reason: reason.trim() || null };
      if (editing && id) await updateMovement(id, body);
      else await addMovement({ item_id: lotId, ...body });
      router.back();
    } catch (e) {
      const msg = errorMessage(e);
      setError(msg.includes('NEGATIVE_STOCK') ? t('stock.notEnough') : msg);
    } finally {
      setBusy(false);
    }
  }

  function remove() {
    Alert.alert(t('stock.deleteMovement'), t('stock.deleteConfirm'), [
      { text: t('common.cancel'), style: 'cancel' },
      {
        text: t('common.delete'), style: 'destructive',
        onPress: () => deleteMovement(id!).then(() => router.back()).catch((e) => setError(errorMessage(e).includes('NEGATIVE_STOCK') ? t('stock.notEnough') : errorMessage(e))),
      },
    ]);
  }

  if (!editing && list.length === 0) {
    return <Screen><Text style={type.body}>{t('stock.noCigars')}</Text></Screen>;
  }

  return (
    <Screen keyboard footer={<Button label={t('common.save')} onPress={save} loading={busy} disabled={!lotId || !dateOk || qty < 1} style={{ flex: 1 }} />}>
      <View style={{ gap: space.lg }}>
        <Text style={type.display} accessibilityRole="header">{editing ? t('stock.editMovement') : t('stock.newMovement')}</Text>

        {lot ? (
          <View style={{ gap: 2 }}>
            <Text style={type.title}>{lotName(lot)}</Text>
            <Text style={type.caption}>{t('stock.inStock', { n: lot.quantity })}{restDaysLeft(lot) > 0 ? ` · ${t('humidor.restingDays', { days: restDaysLeft(lot) })}` : ''}</Text>
          </View>
        ) : (
          <View style={{ gap: 6 }}>
            <Text style={type.label}>{t('stock.pickCigar')}</Text>
            <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 6 }}>
              {list.map((l) => <Chip key={l.id} label={`${lotName(l)} · ${l.acquired_on} (${l.quantity})`} selected={pickedLot === l.id} onPress={() => setPickedLot(l.id)} />)}
            </View>
          </View>
        )}

        {isInitial ? null : (
          <Segmented<'in' | 'out'> value={kind} onChange={setKind} options={[{ value: 'out', label: t('stock.out') }, { value: 'in', label: t('stock.in') }]} />
        )}
        <Stepper label={t('stock.quantity')} value={qty} onChange={setQty} min={1} max={1000} />
        <Field label={t('stock.date')} value={date} onChangeText={setDate} placeholder="YYYY-MM-DD" error={dateOk ? null : 'YYYY-MM-DD'} />
        {isInitial ? null : <Field label={t('stock.reason')} value={reason} onChangeText={setReason} placeholder={t('stock.reasonPlaceholder')} maxLength={200} />}
        {kind === 'in' && !isInitial ? <Text style={type.caption}>{t('stock.hint')}</Text> : null}
        <ErrorText message={error} />
        {editing ? <Button label={t('stock.deleteMovement')} variant="ghost" onPress={remove} /> : null}
      </View>
    </Screen>
  );
}

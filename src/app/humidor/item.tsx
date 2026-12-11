import { formatMoney } from '@/lib/currency';
import { useLocalSearchParams, useRouter } from 'expo-router';
import { useState } from 'react';
import { Alert, Pressable, Text, View } from 'react-native';
import { Button, Card, ErrorText, Field, Icon, Loading, Pill, Row, Screen, SectionTitle } from '@/components/ui';
import { useI18n } from '@/i18n';
import { deleteHumidorItem, humidorMovements, updateHumidorItem } from '@/lib/api';
import { useStartCheckin } from '@/lib/useStartCheckin';
import { cigarTitle, storedFor } from '@/lib/format';
import { restDaysLeft } from '@/lib/humidorMath';
import { supabase } from '@/lib/supabase';
import { colors, fonts, radius, space, type } from '@/lib/theme';
import type { HumidorItem } from '@/lib/types';
import { errorMessage, useAsync } from '@/lib/useAsync';

export default function HumidorItemScreen() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const { t, locale } = useI18n();
  const router = useRouter();
  const startCheckin = useStartCheckin();
  const item = useAsync(async () => {
    const { data, error } = await supabase.from('humidor_items')
      .select('*, cigar:cigars(id, line, vitola, wrapper_shade, brand:brands(name)), humidor:humidors(name, currency)').eq('id', id).single();
    if (error) throw new Error(error.message);
    return data as unknown as HumidorItem & { cigar: { wrapper_shade: string | null }; humidor: { name: string; currency: string } | null };
  }, [id]);
  const moves = useAsync(() => humidorMovements(id), [id]);
  const [acquired, setAcquired] = useState('');
  const [rest, setRest] = useState('');
  const [price, setPrice] = useState('');
  const [notes, setNotes] = useState('');
  const [error, setError] = useState<string | null>(null);

  // The form is filled once per lot; reloading after a movement must not wipe what the user is typing.
  const [loadedId, setLoadedId] = useState<string | null>(null);
  if (item.data && loadedId !== item.data.id) {
    setLoadedId(item.data.id);
    setAcquired(item.data.acquired_on);
    setRest(String(item.data.rest_days));
    setPrice(item.data.price_each != null ? String(item.data.price_each) : '');
    setNotes(item.data.notes ?? '');
  }

  if (item.loading && !item.data) return <Loading />;
  const it = item.data;
  if (!it || !it.cigar) return <Screen><ErrorText message={item.error ?? t('common.error')} /></Screen>;
  const name = cigarTitle({ brand_name: it.cigar.brand?.name, line: it.cigar.line });
  const left = restDaysLeft(it);
  const dateOk = /^\d{4}-\d{2}-\d{2}$/.test(acquired) && !Number.isNaN(Date.parse(acquired));

  async function save() {
    try {
      await updateHumidorItem(id, {
        acquired_on: acquired, rest_days: Number(rest) || 0,
        price_each: price.trim() ? Number(price.replace(',', '.')) : null, notes: notes.trim() || null,
      });
      router.back();
    } catch (e) {
      setError(errorMessage(e));
    }
  }

  function smokeOne() {
    startCheckin({
      cigar: { id: it!.cigar!.id, brand_name: it!.cigar!.brand?.name ?? '', line: it!.cigar!.line, vitola: it!.cigar!.vitola, wrapper_shade: it!.cigar!.wrapper_shade },
      stock: { kind: 'humidor', humidorId: it!.humidor_id, itemId: id },
    });
  }

  const sourceLabel = (src: string) => t(`stock.sources.${src}`);

  return (
    <Screen keyboard footer={<Button label={t('common.save')} onPress={save} disabled={!dateOk} style={{ flex: 1 }} />}>
      <View style={{ gap: space.lg }}>
        <Text style={type.title} accessibilityRole="header">{name}</Text>
        <Text style={type.caption}>{[it.cigar.vitola, t('humidor.storedFor', { time: storedFor(it.acquired_on, t) }), it.price_each ? formatMoney(Number(it.price_each), it.humidor?.currency, locale) : null].filter(Boolean).join(' · ')}</Text>
        <Card style={{ gap: space.sm }}>
          <Row style={{ justifyContent: 'space-between' }}>
            <Text style={type.heading}>{t('stock.inStock', { n: it.quantity })}</Text>
            {left > 0 ? <Pill label={t('humidor.restingDays', { days: left })} tone="warning" /> : <Pill label={t('humidor.ready')} tone="success" />}
          </Row>
          <Button label={t('humidor.smokeOne')} icon="flame-outline" onPress={smokeOne} disabled={it.quantity < 1} />
          <Text style={type.caption}>{t('humidor.smokeOneHint')}</Text>
        </Card>

        <SectionTitle title={t('stock.movements')} action={`+ ${t('stock.newMovement')}`} onAction={() => router.push({ pathname: '/humidor/movement', params: { itemId: id } })} />
        <Text style={type.caption}>{t('stock.hintLot')}</Text>
        {(moves.data ?? []).map((m) => (
          <Pressable key={m.id} accessibilityRole="button" onPress={() => router.push({ pathname: '/humidor/movement', params: { id: m.id, itemId: id } })}
            style={({ pressed }) => ({ flexDirection: 'row', alignItems: 'center', gap: space.md, padding: space.md, borderRadius: radius.md, backgroundColor: colors.surface, borderWidth: 1, borderColor: colors.border, opacity: pressed ? 0.85 : 1 })}>
            <Icon name={m.kind === 'in' ? 'arrow-down-circle-outline' : 'arrow-up-circle-outline'} size={22} color={m.kind === 'in' ? colors.text : colors.accent} />
            <View style={{ flex: 1, gap: 2 }}>
              <Text style={[type.label, { fontFamily: fonts.bold }]}>{m.kind === 'in' ? '+' : '−'}{m.quantity} · {m.moved_on}</Text>
              <Text style={type.caption} numberOfLines={2}>{[sourceLabel(m.source), m.reason].filter(Boolean).join(' · ')}</Text>
            </View>
            <Icon name="chevron-forward" size={18} color={colors.textMuted} />
          </Pressable>
        ))}
        {(moves.data ?? []).length === 0 && !moves.loading ? <Text style={type.caption}>{t('stock.noMovements')}</Text> : null}

        <SectionTitle title={t('stock.lotData')} />
        <Text style={type.caption}>{t('stock.lotHint')}</Text>
        <Field label={t('humidor.acquired')} value={acquired} onChangeText={setAcquired} placeholder="YYYY-MM-DD" error={dateOk ? null : 'YYYY-MM-DD'} />
        <Field label={t('humidor.restDays')} value={rest} onChangeText={(v) => setRest(v.replace(/\D/g, ''))} keyboardType="number-pad" />
        <Field label={`${t('humidor.price')} · ${it.humidor?.currency ?? 'USD'} (${t('common.optional')})`} value={price} onChangeText={setPrice} keyboardType="decimal-pad" />
        <Field label={t('humidor.notes')} value={notes} onChangeText={setNotes} multiline maxLength={500} />
        {it.quantity > 0 ? (
          <Button label={t('stock.moveTitle')} variant="secondary" icon="swap-horizontal-outline" onPress={() => router.push({ pathname: '/humidor/move', params: { itemId: id } })} />
        ) : null}
        <Button label={t('humidor.viewCigar')} variant="secondary" onPress={() => router.push(`/cigar/${it.cigar!.id}`)} />
        <Button label={t('common.delete')} variant="ghost" onPress={() => Alert.alert(t('common.delete'), name, [
          { text: t('common.cancel'), style: 'cancel' },
          { text: t('common.delete'), style: 'destructive', onPress: () => deleteHumidorItem(id).then(() => router.back()) },
        ])} />
        <ErrorText message={error} />
      </View>
    </Screen>
  );
}

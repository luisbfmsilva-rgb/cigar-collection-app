import { useLocalSearchParams, useRouter } from 'expo-router';
import { useState } from 'react';
import { Text, View } from 'react-native';
import { Button, Chip, ErrorText, Field, Loading, Screen, Stepper } from '@/components/ui';
import { useI18n } from '@/i18n';
import { moveLot, myHumidors } from '@/lib/api';
import { cigarTitle } from '@/lib/format';
import { supabase } from '@/lib/supabase';
import { space, type } from '@/lib/theme';
import type { HumidorItem } from '@/lib/types';
import { errorMessage, useAsync } from '@/lib/useAsync';

/** Moves cigars of one lot into another humidor of the user and asks how many days they should stabilize there. */
export default function MoveLot() {
  const { itemId } = useLocalSearchParams<{ itemId: string }>();
  const { t } = useI18n();
  const router = useRouter();
  const lot = useAsync(async () => {
    const { data, error } = await supabase.from('humidor_items')
      .select('*, cigar:cigars(id, line, vitola, brand:brands(name))').eq('id', itemId).single();
    if (error) throw new Error(error.message);
    return data as unknown as HumidorItem;
  }, [itemId]);
  const humidors = useAsync(() => myHumidors(), []);
  const [dest, setDest] = useState<string | null>(null);
  const [qty, setQty] = useState<number | null>(null);
  const [rest, setRest] = useState('0');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  if (!lot.data || !humidors.data) return <Loading />;
  const it = lot.data;
  const others = humidors.data.filter((h) => h.id !== it.humidor_id);
  const q = qty ?? it.quantity;
  const restN = rest === '' ? 0 : Number(rest);

  async function save() {
    if (!dest) return;
    setBusy(true);
    setError(null);
    try {
      await moveLot(it.id, dest, q, restN);
      router.dismissAll();
    } catch (e) {
      const m = errorMessage(e);
      setError(m.includes('NEGATIVE_STOCK') ? t('stock.notEnough') : m);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Screen keyboard footer={<Button label={t('stock.moveConfirm')} onPress={save} loading={busy} disabled={!dest || q < 1} style={{ flex: 1 }} />}>
      <View style={{ gap: space.lg }}>
        <Text style={type.display} accessibilityRole="header">{t('stock.moveTitle')}</Text>
        <View style={{ gap: 2 }}>
          <Text style={type.title}>{cigarTitle({ brand_name: it.cigar?.brand?.name, line: it.cigar?.line ?? '—' })}</Text>
          <Text style={type.caption}>{t('stock.inStock', { n: it.quantity })}</Text>
        </View>
        {others.length === 0 ? <Text style={type.body}>{t('stock.moveNoOther')}</Text> : (
          <View style={{ gap: 6 }}>
            <Text style={type.label}>{t('stock.moveDest')}</Text>
            <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 6 }}>
              {others.map((h) => <Chip key={h.id} label={h.name} selected={dest === h.id} onPress={() => setDest(h.id)} />)}
            </View>
          </View>
        )}
        <Stepper label={t('stock.moveQty')} value={q} min={1} max={it.quantity} onChange={setQty} />
        <Field label={t('stock.moveRest')} hint={t('stock.moveRestHint')} value={rest} onChangeText={(v) => setRest(v.replace(/\D/g, '').slice(0, 4))} keyboardType="number-pad" />
        <ErrorText message={error} />
      </View>
    </Screen>
  );
}

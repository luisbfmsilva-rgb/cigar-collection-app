import { Text, View } from 'react-native';
import { OptionPicker } from '@/components/OptionPicker';
import { Button, Chip } from '@/components/ui';
import { useI18n } from '@/i18n';
import { CUTS } from '@/lib/smokeOptions';
import { space, type } from '@/lib/theme';

export type CutStep = { thirds: number[]; cut: string };

/** One or more cuts during a smoke, each tied to the thirds in which it was used (none selected = whole cigar). */
export function CutPlanEditor({ value, onChange }: { value: CutStep[]; onChange: (v: CutStep[]) => void }) {
  const { t } = useI18n();
  const short = t.list('taste.thirdsShort');
  const set = (i: number, patch: Partial<CutStep>) => onChange(value.map((c, j) => (j === i ? { ...c, ...patch } : c)));
  const used = new Set(value.flatMap((c) => c.thirds));
  return (
    <View style={{ gap: space.md }}>
      {value.map((c, i) => (
        <View key={i} style={{ gap: space.sm }}>
          <OptionPicker title={value.length > 1 ? t('taste.cutN', { n: i + 1 }) : t('taste.cut')} options={CUTS} value={c.cut} onChange={(cut) => set(i, { cut })} />
          {value.length > 1 ? (
            <View style={{ gap: 6 }}>
              <Text style={type.caption}>{t('taste.cutThirds')}</Text>
              <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 6 }}>
                {[1, 2, 3].map((n) => (
                  <Chip key={n} label={short[n]} selected={c.thirds.includes(n)}
                    onPress={() => set(i, { thirds: c.thirds.includes(n) ? c.thirds.filter((x) => x !== n) : [...c.thirds, n] })} />
                ))}
                <Chip label={t('taste.removeCut')} icon="close" onPress={() => onChange(value.filter((_, j) => j !== i))} />
              </View>
            </View>
          ) : null}
        </View>
      ))}
      {value.length < 4 ? (
        <Button label={t('taste.addCut')} variant="secondary"
          onPress={() => {
            if (value.length === 1 && value[0].thirds.length === 0) {
              onChange([{ ...value[0], thirds: [1] }, { thirds: [2, 3], cut: '' }]);
              return;
            }
            onChange([...value, { thirds: [1, 2, 3].filter((n) => !used.has(n)), cut: '' }]);
          }} />
      ) : null}
    </View>
  );
}

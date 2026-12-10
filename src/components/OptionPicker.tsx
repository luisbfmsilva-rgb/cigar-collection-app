import { useState } from 'react';
import { Text, View } from 'react-native';
import { Chip, Field } from '@/components/ui';
import { useI18n } from '@/i18n';
import { space, type } from '@/lib/theme';

type Option = { code: string; label: Record<'en' | 'pt' | 'es', string> };

/** A few common choices as chips, plus "Other" to type anything. The stored value is the preset code or the typed text. */
export function OptionPicker({ title, options, value, onChange }: {
  title: string; options: Option[]; value: string; onChange: (v: string) => void;
}) {
  const { t, locale } = useI18n();
  const isPreset = options.some((o) => o.code === value);
  const [otherOpen, setOtherOpen] = useState(false);
  const custom = (!!value && !isPreset) || otherOpen;
  return (
    <View style={{ gap: space.sm }}>
      <Text style={type.label}>{title}</Text>
      <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 6 }}>
        {options.map((o) => (
          <Chip key={o.code} label={o.label[locale]} selected={value === o.code}
            onPress={() => { setOtherOpen(false); onChange(value === o.code ? '' : o.code); }} />
        ))}
        <Chip label={t('taste.other')} selected={custom}
          onPress={() => { if (custom) { setOtherOpen(false); if (!isPreset) onChange(''); } else { setOtherOpen(true); onChange(''); } }} />
      </View>
      {custom ? (
        <Field value={isPreset ? '' : value} onChangeText={onChange} placeholder={t('taste.otherPlaceholder')} maxLength={60} autoFocus={otherOpen} />
      ) : null}
    </View>
  );
}

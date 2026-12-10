import { useState } from 'react';
import { Modal, Pressable, Text, View } from 'react-native';
import { Button, Icon, Row } from '@/components/ui';
import { useI18n } from '@/i18n';
import { colors, fonts, radius, space, type } from '@/lib/theme';

export type StockChoice = { kind: 'shop' } | { kind: 'humidor'; humidorId: string };

/**
 * "This cigar was: …" — asked when saving a check-in of a cigar the user also keeps in a humidor.
 * Picking one of the user's humidors takes one unit out of its stock; the tobacconist's humidor does not touch stock.
 */
export function StockSourceModal({ visible, humidors, onCancel, onConfirm }: {
  visible: boolean;
  humidors: { humidorId: string; name: string; quantity: number }[];
  onCancel: () => void;
  onConfirm: (c: StockChoice) => void;
}) {
  const { t } = useI18n();
  const [open, setOpen] = useState(false);
  const [choice, setChoice] = useState<StockChoice | null>(null);
  const options: { key: string; label: string; value: StockChoice }[] = [
    ...humidors.map((h) => ({ key: h.humidorId, label: t('stock.humidorLeft', { name: h.name, n: h.quantity }), value: { kind: 'humidor', humidorId: h.humidorId } as StockChoice })),
    { key: 'shop', label: t('stock.shop'), value: { kind: 'shop' } as StockChoice },
  ];
  const current = options.find((o) => choice && o.value.kind === choice.kind && (o.value.kind === 'shop' || (choice.kind === 'humidor' && o.value.humidorId === choice.humidorId)));
  return (
    <Modal visible={visible} transparent animationType="fade" onRequestClose={onCancel}>
      <View style={{ flex: 1, backgroundColor: '#000A', justifyContent: 'center', padding: space.xl }}>
        <View style={{ backgroundColor: colors.bg, borderRadius: radius.lg, borderWidth: 1, borderColor: colors.border, padding: space.lg, gap: space.md }}>
          <Text style={type.title} accessibilityRole="header">{t('stock.wasTitle')}</Text>
          <Pressable onPress={() => setOpen((o) => !o)} accessibilityRole="button" accessibilityLabel={t('stock.wasPick')}
            style={{ minHeight: 48, borderRadius: radius.md, borderWidth: 1, borderColor: open ? colors.accent : colors.border, backgroundColor: colors.surface, paddingHorizontal: space.md, flexDirection: 'row', alignItems: 'center', gap: space.sm }}>
            <Text style={{ flex: 1, color: current ? colors.text : colors.textMuted, fontFamily: fonts.semibold, fontSize: 15 }} numberOfLines={1}>
              {current?.label ?? t('stock.wasPick')}
            </Text>
            <Icon name={open ? 'chevron-up' : 'chevron-down'} size={18} color={colors.textMuted} />
          </Pressable>
          {open ? (
            <View style={{ borderRadius: radius.md, borderWidth: 1, borderColor: colors.border, backgroundColor: colors.surface, overflow: 'hidden' }}>
              {options.map((o, i) => (
                <Pressable key={o.key} accessibilityRole="button" onPress={() => { setChoice(o.value); setOpen(false); }}
                  style={({ pressed }) => ({ minHeight: 48, justifyContent: 'center', paddingHorizontal: space.md, borderTopWidth: i ? 1 : 0, borderTopColor: colors.border, opacity: pressed ? 0.8 : 1 })}>
                  <Text style={{ color: colors.text, fontFamily: fonts.medium, fontSize: 15 }}>{o.label}</Text>
                </Pressable>
              ))}
            </View>
          ) : null}
          <Text style={type.caption}>{t('stock.wasHint')}</Text>
          <Row gap={space.sm}>
            <Button label={t('common.cancel')} variant="ghost" onPress={onCancel} style={{ flex: 1 }} />
            <Button label={t('stock.wasContinue')} onPress={() => choice && onConfirm(choice)} disabled={!choice} style={{ flex: 1 }} />
          </Row>
        </View>
      </View>
    </Modal>
  );
}

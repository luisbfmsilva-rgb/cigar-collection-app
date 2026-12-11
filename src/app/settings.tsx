import Constants from 'expo-constants';
import { useRouter } from 'expo-router';
import { useState } from 'react';
import { Alert, Linking, Pressable, Switch, Text, View } from 'react-native';
import { LanguagePicker } from '@/components/LanguagePicker';
import { PersonRow } from '@/components/PersonRow';
import { Button, Icon, IconName, Screen, SectionTitle } from '@/components/ui';
import { useI18n } from '@/i18n';
import { deleteMyAccount, myBlocks, myPlan, setBlock, updateProfile } from '@/lib/api';
import { useAuth, useMe } from '@/lib/auth';
import { reminderEnabled, setReminderEnabled, syncAgingReminders, syncReadyReminders } from '@/lib/reminders';
import { colors, fonts, space, type } from '@/lib/theme';
import { useAsync } from '@/lib/useAsync';

const LEGAL = {
  terms: process.env.EXPO_PUBLIC_TERMS_URL ?? 'https://longash.app/terms',
  privacy: process.env.EXPO_PUBLIC_PRIVACY_URL ?? 'https://longash.app/privacy',
};

export default function Settings() {
  const { t } = useI18n();
  const [readyOn, setReadyOn] = useState(() => reminderEnabled('ready'));
  const [agingOn, setAgingOn] = useState(() => reminderEnabled('aging'));
  const [smokingOn, setSmokingOn] = useState(() => reminderEnabled('smoking'));
  const router = useRouter();
  const me = useMe();
  const { signOut, refreshProfile } = useAuth();
  const blocked = useAsync(() => myBlocks(), []);
  const plan = useAsync(() => myPlan(), [], { refetchOnFocus: true });

  function confirmDelete() {
    Alert.alert(t('settings.deleteAccount'), t('settings.deleteConfirm'), [
      { text: t('common.cancel'), style: 'cancel' },
      { text: t('common.delete'), style: 'destructive', onPress: () => deleteMyAccount().catch((e) => Alert.alert(t('common.error'), String(e?.message ?? e))) },
    ]);
  }

  return (
    <Screen>
      <View style={{ gap: space.sm }}>
        <Text style={type.display} accessibilityRole="header">{t('settings.title')}</Text>

        <SectionTitle title={t('settings.language')} />
        <LanguagePicker onChange={(locale) => updateProfile({ locale }).then(refreshProfile).catch(() => {})} />

        <SectionTitle title={t('notify.title')} />
        <ToggleRow label={t('notify.friends')} value={me.notify_friends} onChange={(v) => updateProfile({ notify_friends: v }).then(refreshProfile).catch(() => {})} />
        <ToggleRow label={t('notify.ready')} value={readyOn} onChange={(v) => { setReminderEnabled('ready', v); setReadyOn(v); syncReadyReminders(t).catch(() => {}); }} />
        <ToggleRow label={t('notify.aging')} value={agingOn} onChange={(v) => { setReminderEnabled('aging', v); setAgingOn(v); syncAgingReminders(t).catch(() => {}); }} />
        <ToggleRow label={t('notify.smoking')} value={smokingOn} onChange={(v) => { setReminderEnabled('smoking', v); setSmokingOn(v); }} />
        <ToggleRow label={t('notify.progress')} value={me.notify_progress} onChange={(v) => updateProfile({ notify_progress: v }).then(refreshProfile).catch(() => {})} />
        <ToggleRow label={t('notify.creators')} value={me.notify_creators} onChange={(v) => updateProfile({ notify_creators: v }).then(refreshProfile).catch(() => {})} />

        <SectionTitle title={t('plan.title')} />
        <Item icon="diamond-outline"
          label={plan.data ? `${plan.data.plan === 'pro' ? t('plan.pro') : t('plan.free')} · ${t('plan.aiUsed', { used: plan.data.ai_used, limit: plan.data.ai_limit })}` : t('plan.title')}
          onPress={() => router.push('/paywall')} />

        <Item icon="ribbon-outline" label={t('points.open')} onPress={() => router.push('/points')} />

        <SectionTitle title={t('account.title')} />
        <Item icon="id-card-outline" label={`${t('account.title')}: ${t(`account.types.${me.account_type}`)}`} onPress={() => router.push('/account')} />

        {me.is_admin ? (
          <>
            <SectionTitle title={t('settings.admin')} />
            <Item icon="shield-checkmark-outline" label={t('admin.title')} onPress={() => router.push('/admin')} />
          </>
        ) : null}

        <SectionTitle title={t('settings.blocked')} />
        {(blocked.data ?? []).length === 0 ? <Text style={type.caption}>{t('common.empty')}</Text> : null}
        {(blocked.data ?? []).map((p) => (
          <PersonRow key={p.id} p={p} right={<Button label={t('common.unblock')} small variant="secondary" onPress={() => setBlock(p.id, false).then(blocked.reload)} />} />
        ))}

        <SectionTitle title={t('settings.legal')} />
        <Item icon="document-text-outline" label={t('settings.terms')} onPress={() => Linking.openURL(LEGAL.terms)} />
        <Item icon="lock-closed-outline" label={t('settings.privacy')} onPress={() => Linking.openURL(LEGAL.privacy)} />

        <SectionTitle title={t('settings.account')} />
        <Item icon="log-out-outline" label={t('auth.signOut')} onPress={signOut} />
        <Item icon="trash-outline" label={t('settings.deleteAccount')} onPress={confirmDelete} danger />

        <Text style={[type.caption, { textAlign: 'center', marginTop: space.xl }]}>
          {t('settings.version', { v: Constants.expoConfig?.version ?? '1.0.0' })} · build 2026-12-11 · @{me.username}
        </Text>
      </View>
    </Screen>
  );
}

function ToggleRow({ label, value, onChange }: { label: string; value: boolean; onChange: (v: boolean) => void }) {
  return (
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: space.md, minHeight: 52, paddingHorizontal: space.md, borderRadius: 12, backgroundColor: colors.surface }}>
      <Text style={{ flex: 1, color: colors.text, fontFamily: fonts.semibold, fontSize: 15 }}>{label}</Text>
      <Switch value={value} onValueChange={onChange} trackColor={{ true: colors.accent, false: colors.chip }} accessibilityLabel={label} />
    </View>
  );
}

function Item({ icon, label, onPress, danger }: { icon: IconName; label: string; onPress: () => void; danger?: boolean }) {
  const color = danger ? colors.danger : colors.text;
  return (
    <Pressable onPress={onPress} accessibilityRole="button"
      style={({ pressed }) => ({ flexDirection: 'row', alignItems: 'center', gap: space.md, minHeight: 52, paddingHorizontal: space.md, borderRadius: 12, backgroundColor: colors.surface, opacity: pressed ? 0.85 : 1 })}>
      <Icon name={icon} size={20} color={color} />
      <Text style={{ flex: 1, color, fontFamily: fonts.semibold, fontSize: 15 }}>{label}</Text>
      <Icon name="chevron-forward" size={18} color={colors.textMuted} />
    </Pressable>
  );
}

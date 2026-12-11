import { Image } from 'expo-image';
import { useRouter } from 'expo-router';
import { useState } from 'react';
import { Alert, Linking, Pressable, Text, View } from 'react-native';
import { Avatar, Card, Icon, IconButton, Row } from '@/components/ui';
import { useI18n } from '@/i18n';
import { deleteClubPost, setToast, translatePost, type ClubPostRow } from '@/lib/api';
import { timeAgo } from '@/lib/format';
import { publicUrl } from '@/lib/supabase';
import { colors, fonts, radius, space, type } from '@/lib/theme';
import { parseVideo } from '@/lib/video';

/** Long text is cut on screen (like Facebook) with a "see more" toggle. */
const translations = new Map<string, string>();

export function ExpandableText({ text, lines = 6, translate }: { text: string; lines?: number; translate?: { kind: 'club_post' | 'super_post'; id: string } }) {
  const { t, locale } = useI18n();
  const [open, setOpen] = useState(false);
  const [cut, setCut] = useState(false);
  const key = translate ? `${translate.kind}:${translate.id}:${locale}` : '';
  const [shown, setShown] = useState<string | null>(key ? translations.get(key) ?? null : null);
  const [state, setState] = useState<'idle' | 'busy' | 'error'>('idle');
  const [translated, setTranslated] = useState(false);
  async function toggleTranslation() {
    if (translated) { setTranslated(false); return; }
    if (shown) { setTranslated(true); return; }
    if (!translate) return;
    setState('busy');
    try {
      const out = await translatePost(translate.kind, translate.id, locale);
      translations.set(key, out);
      setShown(out);
      setTranslated(true);
      setState('idle');
    } catch {
      setState('error');
    }
  }
  const body = translated && shown ? shown : text;
  return (
    <View>
      <Text style={type.body} numberOfLines={open ? undefined : lines}
        onTextLayout={(e) => { if (!open && e.nativeEvent.lines.length >= lines && body.length > 120) setCut(true); }}>{body}</Text>
      {translate ? (
        <Pressable onPress={toggleTranslation} accessibilityRole="button" disabled={state === 'busy'} style={{ minHeight: 32, justifyContent: 'center' }}>
          <Text style={[type.caption, { color: state === 'error' ? colors.danger : colors.accent, fontFamily: fonts.semibold }]}>
            {state === 'busy' ? t('post.translating') : state === 'error' ? t('post.translateFailed') : translated ? t('post.showOriginal') : t('post.translate')}
          </Text>
        </Pressable>
      ) : null}
      {cut || open ? (
        <Pressable onPress={() => setOpen((o) => !o)} accessibilityRole="button" style={{ minHeight: 32, justifyContent: 'center' }}>
          <Text style={[type.caption, { color: colors.accent, fontFamily: fonts.semibold }]}>{open ? t('post.seeLess') : t('post.seeMore')}</Text>
        </Pressable>
      ) : null}
    </View>
  );
}

export function VideoCard({ url }: { url: string }) {
  const { t } = useI18n();
  const v = parseVideo(url);
  if (!v) return null;
  return (
    <Pressable onPress={() => Linking.openURL(v.url).catch(() => {})} accessibilityRole="link" accessibilityLabel={t('post.watchVideo')}
      style={{ borderRadius: radius.md, overflow: 'hidden', backgroundColor: colors.surfaceAlt }}>
      {v.thumb ? <Image source={{ uri: v.thumb }} style={{ width: '100%', aspectRatio: 16 / 9 }} contentFit="cover" /> : <View style={{ width: '100%', aspectRatio: 16 / 9 }} />}
      <View style={{ position: 'absolute', inset: 0, alignItems: 'center', justifyContent: 'center' }}>
        <View style={{ width: 56, height: 56, borderRadius: 28, backgroundColor: 'rgba(0,0,0,0.6)', alignItems: 'center', justifyContent: 'center' }}>
          <Icon name="play" size={28} color="#fff" />
        </View>
      </View>
      <Text style={[type.caption, { padding: space.sm }]}>{t('post.watchOn', { site: v.provider === 'youtube' ? 'YouTube' : 'Vimeo' })}</Text>
    </Pressable>
  );
}

/** An open post in the feed: text, photo, video link, toast and comments. */
export function PostCard({ post, mine, detail, onChanged }: { post: ClubPostRow; mine?: boolean; detail?: boolean; onChanged?: () => void }) {
  const { t } = useI18n();
  const router = useRouter();
  const [toasted, setToasted] = useState(false);
  const [count, setCount] = useState(post.toast_count);

  function more() {
    const opts: { text: string; style?: 'destructive' | 'cancel'; onPress?: () => void }[] = [];
    if (mine) opts.push({ text: t('common.delete'), style: 'destructive', onPress: () => deleteClubPost(post.id).then(() => onChanged?.()).catch(() => {}) });
    else opts.push({ text: t('common.report'), onPress: () => router.push({ pathname: '/report', params: { kind: 'club_post', id: post.id, userId: post.user_id } }) });
    opts.push({ text: t('common.cancel'), style: 'cancel' });
    Alert.alert('', undefined, opts);
  }

  return (
    <Card style={{ gap: space.sm }}>
      <Row>
        <Pressable onPress={() => router.push(`/user/${post.author.username}`)} style={{ flexDirection: 'row', alignItems: 'center', gap: space.sm, flex: 1 }} accessibilityRole="button">
          <Avatar name={post.author.display_name} url={publicUrl('avatars', post.author.avatar_url)} size={36} seed={post.user_id} />
          <View style={{ flex: 1 }}>
            <Text style={[type.label, { fontFamily: fonts.bold }]} numberOfLines={1}>{post.author.display_name}</Text>
            <Text style={type.caption}>{timeAgo(post.created_at, t)}</Text>
          </View>
        </Pressable>
        <IconButton icon="ellipsis-horizontal" label={t('common.more')} color={colors.textMuted} onPress={more} />
      </Row>
      {post.body ? (detail ? <ExpandableText text={post.body} lines={1000} translate={{ kind: 'club_post', id: post.id }} /> : <ExpandableText text={post.body} translate={{ kind: 'club_post', id: post.id }} />) : null}
      {post.photo_path ? <Image source={{ uri: publicUrl('checkin-photos', post.photo_path) }} style={{ width: '100%', aspectRatio: 4 / 3, borderRadius: radius.md }} contentFit="cover" /> : null}
      {post.video_url ? <VideoCard url={post.video_url} /> : null}
      <Row gap={space.lg}>
        <Pressable accessibilityRole="button" onPress={async () => {
          const next = !toasted;
          setToasted(next);
          setCount((n) => n + (next ? 1 : -1));
          await setToast('club_post', post.id, next).catch(() => {});
        }} style={{ flexDirection: 'row', alignItems: 'center', gap: 6, minHeight: 44 }}>
          <Icon name={toasted ? 'flame' : 'flame-outline'} size={18} color={toasted ? colors.accent : colors.textMuted} />
          <Text style={{ color: toasted ? colors.accent : colors.textMuted, fontFamily: fonts.semibold }}>{t('feed.toast')}{count ? ` · ${count}` : ''}</Text>
        </Pressable>
        <Pressable accessibilityRole="button" onPress={() => { if (!detail) router.push(`/post/${post.id}`); }} style={{ flexDirection: 'row', alignItems: 'center', gap: 6, minHeight: 44 }}>
          <Icon name="chatbubble-outline" size={18} color={colors.textMuted} />
          <Text style={{ color: colors.textMuted, fontFamily: fonts.semibold }}>{t('checkinDetail.comments')}{post.comment_count ? ` · ${post.comment_count}` : ''}</Text>
        </Pressable>
      </Row>
    </Card>
  );
}

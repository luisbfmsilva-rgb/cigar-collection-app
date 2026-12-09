import { Image } from 'expo-image';
import { useRouter } from 'expo-router';
import { useState } from 'react';
import { Alert, Linking, Pressable, Text, View } from 'react-native';
import { Avatar, Card, Icon, IconButton, Row } from '@/components/ui';
import { useI18n } from '@/i18n';
import { deleteClubPost, setToast, type ClubPostRow } from '@/lib/api';
import { timeAgo } from '@/lib/format';
import { publicUrl } from '@/lib/supabase';
import { colors, fonts, radius, space, type } from '@/lib/theme';
import { parseVideo } from '@/lib/video';

/** Long text is cut on screen (like Facebook) with a "see more" toggle. */
export function ExpandableText({ text, lines = 6 }: { text: string; lines?: number }) {
  const { t } = useI18n();
  const [open, setOpen] = useState(false);
  const [cut, setCut] = useState(false);
  return (
    <View>
      <Text style={type.body} numberOfLines={open ? undefined : lines}
        onTextLayout={(e) => { if (!open && e.nativeEvent.lines.length >= lines && text.length > 120) setCut(true); }}>{text}</Text>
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
      {post.body ? (detail ? <Text style={type.body}>{post.body}</Text> : <ExpandableText text={post.body} />) : null}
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

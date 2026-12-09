import { useLocalSearchParams, useRouter } from 'expo-router';
import { useState } from 'react';
import { Alert, Pressable, Text, View } from 'react-native';
import { PostCard } from '@/components/PostCard';
import { Avatar, ErrorText, Field, IconButton, Loading, Row, Screen, SectionTitle } from '@/components/ui';
import { useI18n } from '@/i18n';
import { addComment, comments, deleteComment, getOpenPost } from '@/lib/api';
import { useAuth } from '@/lib/auth';
import { timeAgo } from '@/lib/format';
import { publicUrl } from '@/lib/supabase';
import { colors, fonts, space, type } from '@/lib/theme';
import { errorMessage, useAsync } from '@/lib/useAsync';

export default function PostDetail() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const { t } = useI18n();
  const router = useRouter();
  const { profile } = useAuth();
  const post = useAsync(() => getOpenPost(id), [id]);
  const thread = useAsync(() => comments('club_post', id), [id]);
  const [body, setBody] = useState('');
  const [error, setError] = useState<string | null>(null);

  if (post.loading && !post.data) return <Loading />;
  const p = post.data;
  if (!p) return <Screen><ErrorText message={post.error ?? t('common.error')} /></Screen>;

  async function send() {
    if (!body.trim()) return;
    setError(null);
    try {
      await addComment('club_post', id, body);
      setBody('');
      thread.reload();
    } catch (e) {
      setError(errorMessage(e));
    }
  }

  return (
    <Screen keyboard>
      <View style={{ gap: space.md }}>
        <PostCard post={p} detail mine={p.user_id === profile?.id} onChanged={() => router.back()} />
        <SectionTitle title={`${t('checkinDetail.comments')}${(thread.data ?? []).length ? ` · ${thread.data!.length}` : ''}`} />
        {(thread.data ?? []).map((cm) => {
          const canDelete = cm.user_id === profile?.id || p.user_id === profile?.id;
          return (
            <Row key={cm.id} style={{ alignItems: 'flex-start' }}>
              <Pressable onPress={() => router.push(`/user/${cm.author.username}`)}>
                <Avatar name={cm.author.display_name} url={publicUrl('avatars', cm.author.avatar_url)} size={32} seed={cm.user_id} />
              </Pressable>
              <View style={{ flex: 1 }}>
                <Text style={type.caption}><Text style={{ fontFamily: fonts.bold, color: colors.text }}>{cm.author.display_name}</Text> · {timeAgo(cm.created_at, t)}</Text>
                <Text style={type.body}>{cm.body}</Text>
              </View>
              {canDelete ? (
                <IconButton icon="trash-outline" label={t('common.delete')} size={18} color={colors.textMuted}
                  onPress={() => Alert.alert(t('common.delete'), undefined, [{ text: t('common.cancel'), style: 'cancel' }, { text: t('common.delete'), style: 'destructive', onPress: () => deleteComment(cm.id).then(thread.reload) }])} />
              ) : (
                <IconButton icon="flag-outline" label={t('common.report')} size={18} color={colors.textMuted}
                  onPress={() => router.push({ pathname: '/report', params: { kind: 'comment', id: cm.id, userId: cm.user_id } })} />
              )}
            </Row>
          );
        })}
        <Row style={{ alignItems: 'flex-end' }}>
          <Field value={body} onChangeText={setBody} placeholder={t('checkinDetail.addComment')} multiline maxLength={1000} style={{ flex: 1 }} />
          <IconButton icon="send" label={t('checkinDetail.send')} color={colors.accent} onPress={send} filled />
        </Row>
        <ErrorText message={error} />
      </View>
    </Screen>
  );
}

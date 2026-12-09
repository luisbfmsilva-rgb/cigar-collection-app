import * as ImagePicker from 'expo-image-picker';
import { Image } from 'expo-image';
import { useRouter } from 'expo-router';
import { useState } from 'react';
import { Text, View } from 'react-native';
import { VideoCard } from '@/components/PostCard';
import { Button, ErrorText, Field, Screen } from '@/components/ui';
import { useI18n } from '@/i18n';
import { createOpenPost } from '@/lib/api';
import { radius, space, type } from '@/lib/theme';
import { errorMessage } from '@/lib/useAsync';
import { parseVideo } from '@/lib/video';

/** New open post: text, optional photo, optional YouTube/Vimeo link. Up to 3 a day. */
export default function NewPost() {
  const { t } = useI18n();
  const router = useRouter();
  const [body, setBody] = useState('');
  const [video, setVideo] = useState('');
  const [photo, setPhoto] = useState<{ uri: string; mime: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const parsed = parseVideo(video);
  const badVideo = video.trim().length > 0 && !parsed;

  async function pick(camera: boolean) {
    const opts: ImagePicker.ImagePickerOptions = { mediaTypes: ['images'], quality: 0.7 };
    if (camera) {
      const perm = await ImagePicker.requestCameraPermissionsAsync();
      if (!perm.granted) return;
    }
    const res = camera ? await ImagePicker.launchCameraAsync(opts) : await ImagePicker.launchImageLibraryAsync(opts);
    if (!res.canceled) setPhoto({ uri: res.assets[0].uri, mime: res.assets[0].mimeType ?? 'image/jpeg' });
  }

  async function publish() {
    setBusy(true);
    setError(null);
    try {
      await createOpenPost({ body, photoUri: photo?.uri, mime: photo?.mime, videoUrl: parsed ? parsed.url : undefined });
      router.back();
    } catch (e) {
      const m = errorMessage(e);
      setError(m.includes('POST_LIMIT_DAY') ? t('post.limit') : m);
    } finally {
      setBusy(false);
    }
  }

  const empty = !body.trim() && !photo && !parsed;
  return (
    <Screen keyboard footer={<Button label={t('post.publish')} onPress={publish} loading={busy} disabled={empty || badVideo} style={{ flex: 1 }} />}>
      <View style={{ gap: space.lg }}>
        <Text style={type.display} accessibilityRole="header">{t('post.new')}</Text>
        <Text style={type.body}>{t('post.explain')}</Text>
        <Field value={body} onChangeText={setBody} placeholder={t('post.placeholder')} multiline maxLength={2000} />
        {photo ? <Image source={{ uri: photo.uri }} style={{ width: '100%', height: 200, borderRadius: radius.md }} contentFit="cover" /> : null}
        <View style={{ flexDirection: 'row', gap: space.md }}>
          <Button label={t('post.camera')} variant="secondary" icon="camera-outline" onPress={() => pick(true)} style={{ flex: 1 }} />
          <Button label={photo ? t('common.change') : t('post.gallery')} variant="secondary" icon="image-outline" onPress={() => pick(false)} style={{ flex: 1 }} />
        </View>
        {photo ? <Button label={t('common.remove')} variant="ghost" onPress={() => setPhoto(null)} /> : null}
        <Field label={t('post.videoLink')} value={video} onChangeText={setVideo} placeholder="https://youtube.com/…" autoCapitalize="none" keyboardType="url" autoCorrect={false} />
        {badVideo ? <ErrorText message={t('post.videoInvalid')} /> : null}
        {parsed ? <VideoCard url={parsed.url} /> : null}
        <ErrorText message={error} />
      </View>
    </Screen>
  );
}

import { KEY, sameOrigin } from './_guard.js';

const MAX_CHARS = 600; // a card question or answer; keeps one request from burning many credits

export default async function handler(req, res) {
  if (!KEY) return res.status(404).json({ error: 'ElevenLabs is not configured on this server' });
  if (req.method !== 'POST') return res.status(405).json({ error: 'POST only' });
  if (!sameOrigin(req)) return res.status(403).json({ error: 'forbidden' });
  const { text, voice_id, voice_settings } = req.body || {};
  if (typeof text !== 'string' || !text.trim() || text.length > MAX_CHARS)
    return res.status(400).json({ error: `text must be 1-${MAX_CHARS} characters` });
  if (typeof voice_id !== 'string' || !/^[A-Za-z0-9]{8,40}$/.test(voice_id))
    return res.status(400).json({ error: 'bad voice_id' });
  const body = { text, model_id: 'eleven_flash_v2_5' };
  const speed = Number(voice_settings && voice_settings.speed);
  if (speed >= 0.7 && speed <= 1.2 && speed !== 1) body.voice_settings = { speed };
  const r = await fetch(`https://api.elevenlabs.io/v1/text-to-speech/${voice_id}?output_format=mp3_44100_64`, {
    method: 'POST',
    headers: { 'xi-api-key': KEY, 'Content-Type': 'application/json', Accept: 'audio/mpeg' },
    body: JSON.stringify(body),
  });
  if (!r.ok) return res.status(r.status === 401 ? 502 : r.status).json({ error: 'ElevenLabs error ' + r.status });
  res.setHeader('Content-Type', 'audio/mpeg');
  res.setHeader('Cache-Control', 'public, max-age=86400');
  res.status(200).send(Buffer.from(await r.arrayBuffer()));
}

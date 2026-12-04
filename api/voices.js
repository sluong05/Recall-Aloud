import { KEY, sameOrigin } from './_guard.js';

export default async function handler(req, res) {
  if (!KEY) return res.status(404).json({ error: 'ElevenLabs is not configured on this server' });
  if (!sameOrigin(req)) return res.status(403).json({ error: 'forbidden' });
  const r = await fetch('https://api.elevenlabs.io/v2/voices?page_size=100&sort=name', { headers: { 'xi-api-key': KEY } });
  if (!r.ok) return res.status(502).json({ error: 'ElevenLabs error ' + r.status });
  const j = await r.json();
  const voices = (j.voices || []).map(v => ({ voice_id: v.voice_id, name: v.name, labels: v.labels || {} }));
  res.setHeader('Cache-Control', 'public, s-maxage=3600');
  res.status(200).json({ voices });
}

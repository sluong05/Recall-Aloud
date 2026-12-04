// Shared checks for the ElevenLabs proxy. The API key lives only in Vercel's environment.
export const KEY = process.env.ELEVENLABS_API_KEY;

// Only accept calls made by this site's own pages (blocks other websites from using your credits).
export function sameOrigin(req) {
  const host = req.headers['x-forwarded-host'] || req.headers.host;
  const from = req.headers.origin || req.headers.referer || '';
  try { return !!host && new URL(from).host === host; } catch { return false; }
}

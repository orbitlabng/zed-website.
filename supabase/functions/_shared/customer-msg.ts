// What a customer is allowed to see. Technical details (provider names, keys, limits, database text)
// are written to the server log for you, and the customer gets a calm message instead.
const BUSY = 'ZED is a little busy right now. Please try again in a few seconds.'
const SAFE = /(credits|sign in|suspended|maintenance|access is not active|not available for your plan|send a message|free tries|create a free account)/i
const TECH = /(\bkey\b|api|quota|gemini|groq|claude|openai|provider|rate limit|token|postgres|function|schema|column|relation|violat|duplicate|pgrst|jwt|permission|http|status|\(\d{3}\)|network|error)/i

export function customerMsg(raw: unknown): string {
  const m = String(raw ?? '')
  if (SAFE.test(m) && !TECH.test(m)) return m
  console.error('[hidden from customer]', m)
  return BUSY
}

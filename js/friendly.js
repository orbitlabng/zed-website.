/* Customer-facing error text. Plain messages (credits, sign-in, access) are shown as they are.
   Anything technical (provider names, keys, limits, database text) becomes a calm message. */
window.zedMsg = function (e) {
  var m = String((e && (e.message || e.error)) || (typeof e === 'string' ? e : '') || '');
  var SAFE = /(credits|sign in|suspended|maintenance|access is not active|not available for your plan|unlock|send a message|free tries|create a free account|invalid login|email not confirmed|password|check your email|verify|too many|required|must|enter|choose|paste|valid|already|not found)/i;
  var TECH = /(\bkey\b|api|quota|gemini|groq|claude|openai|provider|rate limit|token|postgres|function|schema|column|relation|violat|duplicate|pgrst|jwt|permission|http|status|\(\d{3}\)|network|fetch|error)/i;
  return (m && SAFE.test(m) && !TECH.test(m)) ? m : 'Something did not go through. Please try again in a few seconds.';
};

// Talking to the chatbot through Django (website/chat/views.py). Django checks the sign-in cookie and the CSRF token,
// and calls the chatbot in a session made from the user's id and this tab's id, so two people never share one.
import { csrfToken } from '@/session'

// Thrown when Django says nobody is signed in, so the page can send them to sign in
export class SignedOut extends Error {}

// A fresh conversation id for this tab. AgentCore wants 33 or more characters; Django accepts 32 to 80.
export function newSessionId() {
  return 'web-' + crypto.randomUUID().replaceAll('-', '')
}

async function post(path, sessionId, body) {
  let response
  try {
    response = await fetch(`/api/chat/${path}`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Session-Id': sessionId,
        'X-CSRFToken': csrfToken(),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    })
  } catch (e) {
    return { errors: [`Can't reach the server (${e.message}).`] }
  }
  if (response.status === 401) {
    throw new SignedOut()
  }
  // A long answer arrives as spaces every few seconds (so CloudFront doesn't give up) and then the JSON, all of
  // which JSON.parse reads fine once it's all there
  const text = await response.text()
  try {
    return JSON.parse(text)
  } catch {
    return { errors: [`The server sent something unexpected (HTTP ${response.status}).`] }
  }
}

// One question: { items: [{kind: 'reply', text} | {kind: 'transcript', title, meeting_date, transcript}], errors }
export function ask(sessionId, prompt) {
  return post('ask', sessionId, { prompt })
}

// The latest meetings for the side panel: { meetings, errors, agent }
export function recentMeetings(sessionId) {
  return post('recent', sessionId)
}

function escapeHtml(text) {
  return text.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c])
}

// Just enough markdown for the chatbot's replies: headings, bullets, bold, italics and inline code.
// It escapes the text first and only then adds tags, so it's safe to show with v-html.
export function formatReply(text) {
  return escapeHtml(text)
    .replace(/^#{1,4} (.+)$/gm, '<span class="h">$1</span>')
    .replace(/^(\s*)[-*] /gm, '$1• ')
    .replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>')
    .replace(/(^|[^*\w])\*(?![\s*])([^*\n]+?)\*(?![*\w])/g, '$1<em>$2</em>')
    .replace(/`([^`]+)`/g, '<code>$1</code>')
}

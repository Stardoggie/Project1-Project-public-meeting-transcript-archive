<script setup>
import { nextTick, onMounted, ref, useTemplateRef, watch } from 'vue'
import { useRouter } from 'vue-router'
import MeetingCard from '@/components/MeetingCard.vue'
import TranscriptCard from '@/components/TranscriptCard.vue'
import { ask, formatReply, newSessionId, recentMeetings, SignedOut } from '@/chat'
import { forgetSignIn, session } from '@/session'

const SUGGESTIONS = [
  'What were the most discussed topics this year?',
  'Which meetings mentioned parking?',
  'Which governing bodies are in the archive?',
]

const router = useRouter()
const log = useTemplateRef('log')
const promptBox = useTemplateRef('prompt-box')

let sessionId = newSessionId()
let nextId = 0
// The conversation so far: {kind: 'user' | 'reply' | 'transcript' | 'note' | 'error', ...}
const thread = ref([])
const prompt = ref('')
const busy = ref(false)

// The side panel; null meetings while they load
const recent = ref({ meetings: null, errors: [] })
// Which chatbot this is, when it's a local one (empty when deployed)
const agent = ref('')

function add(item) {
  thread.value.push({ id: nextId++, ...item })
}

function leave() {
  router.replace({ path: '/signin', query: { next: '/chat' } })
}

// Signed out meanwhile (another tab, or the session ran out): the watch below sends them to sign in again
function toSignIn() {
  if (session.authenticated) forgetSignIn()
  else leave()
}

// Signing out with the masthead's button leaves this page too
watch(
  () => session.authenticated,
  (signedIn) => {
    if (!signedIn) leave()
  },
)

// Keep the newest message in view
watch(
  () => [thread.value.length, busy.value],
  async () => {
    await nextTick()
    if (log.value) log.value.scrollTop = log.value.scrollHeight
  },
)

async function send(text) {
  if (busy.value || !text.trim()) return
  add({ kind: 'user', text })
  busy.value = true
  try {
    const result = await ask(sessionId, text)
    for (const item of result.items || []) {
      add(item.kind === 'reply' ? { kind: 'reply', text: item.text } : { ...item, kind: 'transcript' })
    }
    for (const error of result.errors || []) add({ kind: 'error', text: error })
  } catch (e) {
    if (e instanceof SignedOut) return toSignIn()
    add({ kind: 'error', text: e.message })
  } finally {
    busy.value = false
  }
  // The box is disabled while the chatbot works, so it can only take focus again once Vue has re-enabled it
  await nextTick()
  promptBox.value?.focus()
}

function submit() {
  const text = prompt.value.trim()
  if (!text || busy.value) return
  prompt.value = ''
  nextTick(autosize)
  send(text)
}

// Enter sends; Shift+Enter makes a new line. Not while an input method is still composing a character.
function onKeydown(event) {
  if (event.key === 'Enter' && !event.shiftKey && !event.isComposing) {
    event.preventDefault()
    submit()
  }
}

function autosize() {
  const box = promptBox.value
  if (!box) return
  box.style.height = 'auto'
  box.style.height = Math.min(box.scrollHeight + 2, 160) + 'px'
}

function newConversation() {
  sessionId = newSessionId()
  thread.value = []
  add({ kind: 'note', text: 'Started a new conversation.' })
  promptBox.value?.focus()
}

async function loadRecent() {
  recent.value = { meetings: null, errors: [] }
  try {
    const result = await recentMeetings(sessionId)
    recent.value = { meetings: result.meetings || [], errors: result.errors || [] }
    agent.value = result.agent || ''
  } catch (e) {
    if (e instanceof SignedOut) return toSignIn()
    recent.value = { meetings: [], errors: [e.message] }
  }
}

onMounted(() => {
  loadRecent()
  promptBox.value?.focus()
})
</script>

<template>
  <div class="chat-page">
    <div class="chat">
      <main ref="log" class="log" aria-live="polite">
        <div class="column thread">
          <section class="intro">
            <div class="intro-head">
              <h1 class="section-title">Ask the archive</h1>
              <span v-if="agent" class="agent">{{ agent }}</span>
              <button type="button" :disabled="busy" @click="newConversation">New conversation</button>
            </div>
            <p>Ask about any meeting and what was said in it. Every answer names the meeting it comes from.</p>
            <div class="suggestions">
              <button v-for="suggestion in SUGGESTIONS" :key="suggestion" type="button" :disabled="busy"
                @click="send(suggestion)">
                {{ suggestion }}
              </button>
            </div>
          </section>

          <template v-for="item in thread" :key="item.id">
            <div v-if="item.kind === 'user'" class="msg user">{{ item.text }}</div>
            <!-- formatReply escapes the text before adding its few tags, so v-html is safe here -->
            <div v-else-if="item.kind === 'reply'" class="msg agent" v-html="formatReply(item.text)"></div>
            <TranscriptCard v-else-if="item.kind === 'transcript'" :item="item" />
            <div v-else-if="item.kind === 'error'" class="error" role="alert">{{ item.text }}</div>
            <div v-else class="note">{{ item.text }}</div>
          </template>

          <div v-if="busy" class="msg agent typing" aria-label="The assistant is looking through the archive">
            <span></span><span></span><span></span>
          </div>
        </div>
      </main>

      <footer class="composer">
        <div class="column">
          <form class="row" @submit.prevent="submit">
            <textarea ref="prompt-box" v-model="prompt" rows="1" aria-label="Your question" :disabled="busy"
              placeholder="Ask a question… (Enter to send, Shift+Enter for a new line)" @input="autosize"
              @keydown="onKeydown"></textarea>
            <button class="primary" type="submit" :disabled="busy">Send</button>
          </form>
          <div class="busy">{{ busy ? 'Looking through the archive…' : '' }}</div>
        </div>
      </footer>
    </div>

    <aside class="sidebar" aria-labelledby="recent-title">
      <h2 id="recent-title" class="section-title">Recent meetings</h2>
      <div v-if="recent.meetings === null" class="recent-list" aria-busy="true">
        <div v-for="n in 3" :key="n" class="card skeleton"></div>
      </div>
      <div v-else-if="recent.meetings.length" class="recent-list">
        <MeetingCard v-for="meeting in recent.meetings" :key="`${meeting.meeting_date} ${meeting.title}`"
          :meeting="meeting" :disabled="busy" @ask="send" />
      </div>
      <div v-else-if="recent.errors.length" class="recent-error">
        <p class="quiet">The recent meetings couldn't be loaded: {{ recent.errors.join(' ') }}</p>
        <button type="button" @click="loadRecent">Try again</button>
      </div>
      <!-- Meetings dated in the future aren't listed: they haven't taken place yet -->
      <p v-else class="quiet">No meetings have taken place yet.</p>
    </aside>
  </div>
</template>

<style scoped>
/* Fills the screen under the masthead: the conversation scrolls, the question box stays at the bottom.
   main.css gives #app a fixed height while this page is showing. */
.chat-page {
  flex: 1;
  min-height: 0;
  width: 100%;
  max-width: 1240px;
  margin: 0 auto;
  display: grid;
  grid-template-columns: minmax(0, 1fr) 330px;
}

.chat {
  display: flex;
  flex-direction: column;
  min-height: 0;
  min-width: 0;
}

.column {
  width: 100%;
  max-width: 800px;
  margin: 0 auto;
  padding: 0 16px;
}

.sidebar {
  min-height: 0;
  overflow-y: auto;
  border-left: 1px solid var(--border);
  padding: 20px 16px;
  background: color-mix(in srgb, var(--panel) 45%, var(--bg));
}

.section-title {
  margin: 4px 0 10px;
}

/* The conversation */
.log {
  flex: 1;
  overflow-y: auto;
}

.thread {
  padding-top: 20px;
  padding-bottom: 20px;
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.intro {
  display: flex;
  flex-direction: column;
  gap: 8px;
  margin-bottom: 8px;
}

.intro p {
  margin: 0 0 4px;
  color: var(--muted);
}

.intro-head {
  display: flex;
  align-items: center;
  gap: 12px;
}

.intro-head .section-title {
  flex: 1;
  margin: 0;
}

.agent {
  color: var(--muted);
  font-size: 12px;
}

.suggestions {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.suggestions button {
  border-radius: 999px;
  font-size: 13.5px;
  padding: 5px 13px;
}

.msg {
  max-width: 85%;
  padding: 10px 14px;
  border-radius: 14px;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}

.msg.user {
  align-self: flex-end;
  background: var(--user);
  color: var(--user-text);
  border-bottom-right-radius: 4px;
}

.msg.agent {
  align-self: flex-start;
  background: var(--panel);
  border: 1px solid var(--border);
  box-shadow: var(--shadow);
  border-bottom-left-radius: 4px;
}

/* The tags formatReply adds aren't in this template, so they need :deep() to be styled */
.msg :deep(.h) {
  display: block;
  font-family: var(--serif);
  font-size: 16px;
}

.msg :deep(code) {
  font-family: ui-monospace, Consolas, monospace;
  font-size: 13px;
}

.typing {
  display: flex;
  gap: 5px;
  align-items: center;
  padding: 14px 16px;
}

.typing span {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--muted);
  animation: blink 1.2s infinite;
}

.typing span:nth-child(2) {
  animation-delay: 0.2s;
}

.typing span:nth-child(3) {
  animation-delay: 0.4s;
}

@keyframes blink {
  0%,
  80%,
  100% {
    opacity: 0.25;
  }
  40% {
    opacity: 1;
  }
}

.note {
  align-self: center;
  color: var(--muted);
  font-size: 13px;
}

.error {
  align-self: stretch;
}

/* The question box */
.composer {
  flex: none;
  border-top: 1px solid var(--border);
  background: var(--panel);
}

.composer .column {
  padding-top: 12px;
  padding-bottom: 14px;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.row {
  display: flex;
  gap: 8px;
  align-items: flex-end;
}

textarea {
  font: inherit;
  color: var(--text);
  background: var(--bg);
  border: 1px solid var(--border);
  border-radius: 10px;
  padding: 9px 12px;
  flex: 1;
  resize: none;
  min-height: 44px;
  max-height: 160px;
}

.row button {
  min-height: 44px;
  padding: 0 18px;
}

.busy {
  color: var(--muted);
  font-size: 12.5px;
  min-height: 16px;
}

/* Recent meetings */
.recent-list {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.recent-list .skeleton {
  min-height: 132px;
}

.recent-error {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 8px;
}

.recent-error p {
  margin: 0;
}

@media (prefers-reduced-motion: reduce) {
  .typing span {
    animation: none;
  }
}

/* Narrow screens: the recent meetings become a strip above the chat that scrolls sideways */
@media (max-width: 880px) {
  .chat-page {
    grid-template-columns: minmax(0, 1fr);
    grid-template-rows: auto minmax(0, 1fr);
  }

  .sidebar {
    order: -1;
    border-left: 0;
    border-bottom: 1px solid var(--border);
    padding: 12px 16px;
    overflow: visible;
  }

  .recent-list {
    flex-direction: row;
    overflow-x: auto;
    padding-bottom: 4px;
    scroll-snap-type: x mandatory;
  }

  .recent-list > * {
    flex: 0 0 min(280px, 85%);
    scroll-snap-align: start;
  }

  .recent-list .skeleton {
    min-height: 110px;
  }
}

@media (max-width: 560px) {
  .agent {
    display: none;
  }

  .msg {
    max-width: 92%;
  }
}
</style>

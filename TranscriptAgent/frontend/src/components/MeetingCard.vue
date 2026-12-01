<script setup>
import { computed } from 'vue'

// One of the recent meetings: { title, governing_body, meeting_date, status, transcript_available }
const props = defineProps({
  meeting: { type: Object, required: true },
  disabled: { type: Boolean, default: false },
})
// Each button asks the chatbot a question about this meeting
const emit = defineEmits(['ask'])

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

// Read the date as written: new Date() would shift it by the time zone and could show the day before
const date = computed(() => {
  const [year, month, day] = props.meeting.meeting_date.split('-')
  return { month: MONTHS[Number(month) - 1] || month, day: String(Number(day)), year }
})

const where = computed(
  () => `"${props.meeting.title}" (${props.meeting.governing_body}, ${props.meeting.meeting_date})`,
)
</script>

<template>
  <article class="meeting">
    <div class="date" :aria-label="meeting.meeting_date">
      <span class="mon">{{ date.month }}</span>
      <span class="day">{{ date.day }}</span>
      <span class="yr">{{ date.year }}</span>
    </div>
    <div class="info">
      <div class="who">{{ meeting.governing_body }}</div>
      <h3>{{ meeting.title }}</h3>
      <div class="tags">
        <span class="tag status" :class="meeting.status">{{ meeting.status }}</span>
      </div>
      <div class="actions">
        <button type="button" :disabled="disabled" @click="emit('ask', `Summarize the meeting ${where}.`)">
          Summarize
        </button>
        <button v-if="meeting.transcript_available" type="button" :disabled="disabled"
          @click="emit('ask', `Show me the full transcript of ${where}.`)">
          Full transcript
        </button>
      </div>
    </div>
  </article>
</template>

<style scoped>
.meeting {
  background: var(--panel);
  border: 1px solid var(--border);
  border-radius: 12px;
  box-shadow: var(--shadow);
  padding: 14px;
  display: flex;
  gap: 14px;
  min-width: 0;
}

.date {
  flex: none;
  width: 56px;
  text-align: center;
  border-radius: 8px;
  overflow: hidden;
  align-self: flex-start;
  border: 1px solid var(--border);
  background: var(--bg);
}

.date span {
  display: block;
}

.mon {
  background: var(--accent);
  color: var(--accent-text);
  font-size: 11px;
  font-weight: 700;
  letter-spacing: 0.08em;
  padding: 3px 0;
}

.day {
  font: 600 22px/1.15 var(--serif);
  padding-top: 4px;
}

.yr {
  font-size: 11px;
  color: var(--muted);
  padding-bottom: 4px;
}

.info {
  min-width: 0;
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.who {
  font-size: 12px;
  color: var(--muted);
  overflow-wrap: anywhere;
}

h3 {
  font: 600 17px/1.25 var(--serif);
  margin: 0;
  overflow-wrap: anywhere;
}

.tags {
  margin-top: 0;
}

.status {
  font-weight: 600;
  text-transform: capitalize;
}

.status.archived {
  background: var(--ok-bg);
  color: var(--ok);
}

.status.recorded,
.status.transcribing {
  background: var(--wait-bg);
  color: var(--wait);
}

.status.scheduled {
  background: var(--idle-bg);
  color: var(--idle);
}

.actions {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  margin-top: auto;
  padding-top: 4px;
}

.actions button {
  font-size: 13px;
  padding: 4px 10px;
}
</style>

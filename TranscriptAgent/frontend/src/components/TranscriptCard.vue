<script setup>
// A meeting's full transcript, which the chatbot sends whole instead of retyping it: { title, meeting_date, transcript }
const props = defineProps({
  item: { type: Object, required: true },
})

function download() {
  const link = document.createElement('a')
  link.href = URL.createObjectURL(new Blob([props.item.transcript], { type: 'text/plain' }))
  // Characters Windows and macOS don't allow in a file name (and control characters) become underscores
  link.download = `${props.item.title} ${props.item.meeting_date}`.replace(/[<>:"/\\|?*\p{Cc}]/gu, '_') + '.txt'
  link.click()
  URL.revokeObjectURL(link.href)
}
</script>

<template>
  <div class="transcript">
    <strong>Full transcript: {{ item.title }} ({{ item.meeting_date }})</strong>
    <pre>{{ item.transcript }}</pre>
    <div class="actions">
      <button type="button" @click="download">Download .txt</button>
    </div>
  </div>
</template>

<style scoped>
.transcript {
  align-self: stretch;
  background: var(--panel);
  border: 1px solid var(--border);
  border-left: 4px solid var(--gold);
  border-radius: 12px;
  padding: 14px 16px;
  box-shadow: var(--shadow);
}

strong {
  font-family: var(--serif);
  font-size: 16px;
}

pre {
  white-space: pre-wrap;
  max-height: 360px;
  overflow-y: auto;
  margin: 10px 0 0;
  font: 14px/1.6 var(--serif);
}

.actions {
  display: flex;
  gap: 8px;
  margin-top: 10px;
}
</style>

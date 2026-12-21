const notice = document.querySelector('#notice');
let refreshId = 0;
async function refresh() {
  const current = ++refreshId;
  try {
    const response = await fetch('/api/status');
    if (!response.ok) throw new Error('Status unavailable');
    const state = await response.json();
    if (current !== refreshId) return;
    document.querySelector('#status').textContent = [state.model, state.os,
      `Uptime: ${state.uptime_seconds} seconds`,
      `Disk free: ${(state.disk.free / 1073741824).toFixed(1)} GiB`,
      `Docker usage: ${state.docker_usage || 'Unavailable (not installed or no access)'}`,
      ...Object.entries(state.tasks).map(([task, record]) => `${task}: ${record.result} at ${record.finished || record.started}`)].join('\n');
    Object.entries(state.tasks).forEach(([task, record]) => {
      const indicator = document.querySelector(`#result-${task}`);
      indicator.textContent = `${record.result} · ${record.finished || record.started}`;
      const resultClasses = {success: 'success', failed: 'failure'};
      indicator.className = resultClasses[record.result] || '';
    });
    document.querySelectorAll('button').forEach(button => { button.disabled = state.active || (!state.is_pi && ['pip-update', 'pi-apps-update'].includes(button.dataset.task)); });
    const logs = await fetch(`/api/logs/${document.querySelector('#log-task').value}?lines=${document.querySelector('#log-lines').value}&errors_only=${document.querySelector('#errors').checked}`);
    if (!logs.ok) throw new Error('Logs unavailable');
    const output = await logs.json();
    if (current !== refreshId) return;
    document.querySelector('#logs').textContent = output.lines.join('\n');
    notice.textContent = state.active ? 'Maintenance running…' : 'Ready';
  } catch (error) { if (current === refreshId) notice.textContent = error.message; }
}
document.querySelector('#tasks').addEventListener('click', async event => {
  const task = event.target.dataset.task;
  if (!task || !window.confirm(`Run ${task} maintenance now? This can change the system.`)) return;
  try {
    const response = await fetch(`/api/run/${task}`, {method: 'POST', headers: {'X-Pi-Maintenance': '1'}});
    const result = await response.json();
    if (!response.ok) throw new Error(result.detail);
    document.querySelector('#log-task').value = task;
    await refresh();
  } catch (error) { notice.textContent = error.message; window.alert(error.message); }
});
document.querySelector('#log-lines').addEventListener('change', refresh);
document.querySelector('#log-task').addEventListener('change', refresh);
document.querySelector('#errors').addEventListener('change', refresh);
await refresh();
setInterval(refresh, 30000);

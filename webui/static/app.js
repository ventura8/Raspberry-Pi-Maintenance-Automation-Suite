const notice = document.querySelector('#notice');
async function refresh() {
  try {
    const response = await fetch('/api/status');
    if (!response.ok) throw new Error('Status unavailable');
    const state = await response.json();
    document.querySelector('#status').textContent = [state.model, state.os,
      `Uptime: ${state.uptime_seconds} seconds`,
      `Disk free: ${(state.disk.free / 1073741824).toFixed(1)} GiB`,
      `Docker usage: ${state.docker_usage || 'Unavailable (not installed or no access)'}`,
      ...Object.entries(state.tasks).map(([task, record]) => `${task}: ${record.result} at ${record.finished || record.started}`)].join('\n');
    Object.entries(state.tasks).forEach(([task, record]) => {
      const indicator = document.querySelector(`#result-${task}`);
      indicator.textContent = `${record.result} · ${record.finished || record.started}`;
      indicator.className = record.result === 'success' ? 'success' : record.result === 'failed' ? 'failure' : '';
    });
    document.querySelectorAll('button').forEach(button => { button.disabled = state.active || (!state.is_pi && ['pip-update', 'pi-apps-update'].includes(button.dataset.task)); });
    const logs = await fetch(`/api/logs/${document.querySelector('#log-task').value}?lines=${document.querySelector('#log-lines').value}&errors_only=${document.querySelector('#errors').checked}`);
    if (!logs.ok) throw new Error('Logs unavailable');
    document.querySelector('#logs').textContent = (await logs.json()).lines.join('\n');
    notice.textContent = state.active ? 'Maintenance running…' : 'Ready';
  } catch (error) { notice.textContent = error.message; }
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
refresh();
setInterval(refresh, 30000);

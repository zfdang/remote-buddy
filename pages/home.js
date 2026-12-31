// All previews are local to this page. With no JS, show the full descriptions.
for (const group of document.querySelectorAll('.choices')) {
  const options = [...group.querySelectorAll('.options button')];
  const gain = group.querySelector('.gain');
  const cycle = group.querySelector('#cycle');
  const levels = options.map(() => 12);
  let current = 0;

  function select(index) {
    current = index;
    options.forEach((button, i) => {
      button.setAttribute('aria-pressed', String(index === i));
      document.getElementById(button.getAttribute('aria-controls')).hidden = i !== index;
    });
    if (gain) {
      gain.querySelector('input').value = levels[current];
      gain.querySelector('output').value = levels[current] + ' dB';
    }
  }

  options.forEach((button, i) => button.addEventListener('click', () => select(i)));
  if (gain) {
    gain.hidden = false;
    gain.querySelector('input').addEventListener('input', event => {
      levels[current] = event.target.valueAsNumber;
      gain.querySelector('output').value = levels[current] + ' dB';
    });
  }
  if (cycle) {
    cycle.hidden = false;
    cycle.addEventListener('click', () => select((current + 1) % options.length));
  }
  select(0);
}

// All previews are local to this page. With no JS, show the full descriptions.
for (const group of document.querySelectorAll('.choices')) {
  const options = [...group.querySelectorAll('.options button')];
  const cycle = group.querySelector('#cycle');
  let current = 0;

  function select(index) {
    current = index;
    options.forEach((button, i) => {
      button.setAttribute('aria-pressed', String(index === i));
      document.getElementById(button.getAttribute('aria-controls')).hidden = i !== index;
    });
  }

  options.forEach((button, i) => button.addEventListener('click', () => select(i)));
  if (cycle) {
    cycle.hidden = false;
    cycle.addEventListener('click', () => select((current + 1) % options.length));
  }
  select(0);
}

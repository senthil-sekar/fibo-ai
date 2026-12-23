const exchange = document.querySelector('#exchange');
const buttons = document.querySelectorAll('.examples button');
const examples = [
  [...exchange.children],
  [
    ['ask', 'Remember that my bicycle is in locker 24.'],
    ['answer', 'Save “Bicycle in locker 24” as a memory?'],
    ['ask', 'Yes, please.'],
    ['answer', 'Saved. You can find it in Library under Memories.']
  ],
  [
    ['ask', 'When can we check in at the cabin?'],
    ['answer', 'Your booking says check-in starts at 4 PM on Friday.'],
    ['ask', 'And checkout?'],
    ['answer', 'By 11 AM on Sunday, according to your booking confirmation.']
  ]
];
buttons.forEach((button, index) => {
  button.addEventListener('click', () => {
    buttons.forEach(item => item.setAttribute('aria-pressed', String(item === button)));
    const bubbles = examples[index].map(item => {
      if (item instanceof HTMLElement) return item;
      const p = document.createElement('p');
      p.className = item[0];
      p.textContent = item[1];
      return p;
    });
    exchange.replaceChildren(...bubbles);
  });
});

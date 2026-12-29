import { renderToStaticMarkup } from 'react-dom/server';
import { expect, it, vi } from 'vitest';
import DiagnosticsCard from './DiagnosticsCard';

vi.mock('@capacitor/core', () => ({ registerPlugin: () => ({}) }));

// Markup only: there is no DOM environment, so the native answer is not covered.
it('shows every JavaScript counter and the reset button', () => {
  const html = renderToStaticMarkup(<DiagnosticsCard />);
  for (const text of ['Eventos del temporizador, tarde', 'Eventos del plugin, a tiempo', 'Envíos iniciados', 'Envíos exitosos', 'Envíos fallidos', 'Reiniciar contadores']) {
    expect(html).toContain(text);
  }
});

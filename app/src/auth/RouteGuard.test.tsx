import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, it, vi } from 'vitest';
import { AuthContext, type AuthState } from './authContext';
import { RouteGuard } from './RouteGuard';

// This project has no DOM environment (jsdom), which @testing-library/react
// needs, so the guard is rendered to markup and <Navigate> becomes a marker.
vi.mock('react-router', () => ({
  Navigate: ({ to }: { to: string }) => <i data-redirect={to} />,
}));

function render(state: AuthState): string {
  return renderToStaticMarkup(
    <AuthContext.Provider
      value={{ state, userId: null, signIn: vi.fn(), signOut: vi.fn(), reloadProfile: vi.fn() }}
    >
      <RouteGuard role="kitchen">KITCHEN SCREEN</RouteGuard>
    </AuthContext.Provider>,
  );
}

const profile = { id: 'u1', org_id: 'o1', display_name: 'Test', on_shift: false };

describe('RouteGuard', () => {
  it('redirects to /login without a session', () => {
    expect(render({ status: 'signed_out' })).toBe('<i data-redirect="/login"></i>');
  });

  it('shows the screen to the matching role', () => {
    expect(render({ status: 'ready', profile: { ...profile, role: 'kitchen' } })).toBe(
      'KITCHEN SCREEN',
    );
  });

  it('redirects another role to its own home', () => {
    expect(render({ status: 'ready', profile: { ...profile, role: 'plant' } })).toBe(
      '<i data-redirect="/planta"></i>',
    );
  });

  it('explains a missing profile and offers to sign out', () => {
    const html = render({ status: 'no_profile' });
    expect(html).toContain(
      'Tu cuenta aún no tiene un perfil asignado. Contacta al administrador.',
    );
    expect(html).toContain('Cerrar sesión');
    expect(html).not.toContain('KITCHEN SCREEN');
  });

  it('tries again by itself when the profile could not be loaded', () => {
    expect(render({ status: 'profile_error' })).toContain('Volveremos a intentar solos.');
  });

  it('explains a role without a screen', () => {
    const html = render({ status: 'ready', profile: { ...profile, role: 'admin' } });
    expect(html).toContain('Rol no disponible');
    expect(html).not.toContain('KITCHEN SCREEN');
  });
});

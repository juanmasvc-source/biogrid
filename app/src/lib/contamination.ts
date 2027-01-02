import type { ContaminationReason } from './database.types';

/** Main material found in a rejected bin. Same list as the enum in 0017. */
export const CONTAMINATION_REASONS: readonly {
  value: ContaminationReason;
  label: string;
  /** Completes "No se recogió: había …" on the kitchen screen. */
  found: string;
}[] = [
  { value: 'plastic', label: 'Plástico', found: 'plástico' },
  { value: 'glass', label: 'Vidrio', found: 'vidrio' },
  { value: 'metal', label: 'Metal', found: 'metal' },
  { value: 'other', label: 'Otro material no permitido', found: 'materiales no permitidos' },
];

/** Same limit as the check in 0017. */
export const MAX_NOTE_LENGTH = 140;

export function contaminationReason(value: ContaminationReason | null) {
  return CONTAMINATION_REASONS.find((reason) => reason.value === value);
}

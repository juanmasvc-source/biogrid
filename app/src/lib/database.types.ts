/**
 * Hand-written database types, derived from supabase/migrations/0001-0019.
 * Update this file in the same change as any migration that alters the schema.
 *
 * Insert and Update types list only the columns that `authenticated` may
 * write (column GRANTs). `never` means clients cannot perform that operation.
 * PostGIS `geography` columns are typed `unknown`: clients must not read them.
 * Left out on purpose: `shift_report_tokens`, `issue_report_token` and
 * `report_location` (0015), used only by the native Android code.
 */

export type UserRole = 'kitchen' | 'recycler' | 'plant' | 'distributor' | 'admin';
export type FillLevel = 'empty' | 'p50' | 'p75' | 'p80_90';
export type RequestStatus =
  | 'pending_offer'
  | 'accepted'
  | 'collected'
  | 'expired'
  | 'rejected_contaminated'
  | 'cancelled';
/** Main material found in a bin rejected at pickup (0017). */
export type ContaminationReason = 'plastic' | 'glass' | 'metal' | 'other';
export type OfferStatus = 'offered' | 'accepted' | 'declined' | 'expired';
export type BatchStatus =
  | 'in_transit'
  | 'arrived'
  | 'weighed'
  | 'fed_to_digester'
  | 'disputed_contaminated';

export type Database = {
  public: {
    Tables: {
      organizations: {
        Row: {
          id: string;
          name: string;
          kind: 'kitchen' | 'plant' | 'recycler_assoc' | 'distributor' | 'admin';
          zone_label: string | null;
          location: unknown;
          created_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
      profiles: {
        Row: {
          id: string;
          org_id: string | null;
          role: UserRole;
          display_name: string;
          on_shift: boolean;
          created_at: string;
          updated_at: string;
          /** Written by the server only (0014). */
          shift_started_at: string | null;
          shift_session_id: string | null;
        };
        Insert: never;
        Update: {
          display_name?: string;
          on_shift?: boolean;
          updated_at?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'profiles_org_id_fkey';
            columns: ['org_id'];
            isOneToOne: false;
            referencedRelation: 'organizations';
            referencedColumns: ['id'];
          },
        ];
      };
      bins: {
        Row: {
          id: string;
          org_id: string;
          label: string;
          qr_code: string;
          fill_level: FillLevel;
          clean_confirmed: boolean;
          location: unknown;
          created_at: string;
          updated_at: string;
          /** Last change saved with `save_bin_state` (0019). */
          last_change_id: string | null;
          last_change_at: string | null;
        };
        Insert: never;
        Update: {
          fill_level?: FillLevel;
          clean_confirmed?: boolean;
          updated_at?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'bins_org_id_fkey';
            columns: ['org_id'];
            isOneToOne: false;
            referencedRelation: 'organizations';
            referencedColumns: ['id'];
          },
        ];
      };
      pickup_requests: {
        Row: {
          id: string;
          bin_id: string;
          status: RequestStatus;
          created_by: string | null;
          accepted_by: string | null;
          accepted_at: string | null;
          /** Above 1 after an accepted pickup was released or overdue (0012). */
          dispatch_round: number;
          wait_started_at: string | null;
          /** Always set while `accepted` (0012). */
          pickup_deadline: string | null;
          /** The reason and the time are set only while `rejected_contaminated` (0017). */
          rejection_reason: ContaminationReason | null;
          rejection_note: string | null;
          rejected_at: string | null;
          created_at: string;
          updated_at: string;
        };
        Insert: {
          bin_id: string;
          created_by: string;
        };
        Update: {
          status?: RequestStatus;
          updated_at?: string;
        };
        Relationships: [
          {
            foreignKeyName: 'pickup_requests_bin_id_fkey';
            columns: ['bin_id'];
            isOneToOne: false;
            referencedRelation: 'bins';
            referencedColumns: ['id'];
          },
        ];
      };
      pickup_offers: {
        Row: {
          id: string;
          request_id: string;
          recycler_id: string;
          rank: number;
          approx_distance_m: number | null;
          dispatch_round: number;
          released_at: string | null;
          offered_at: string;
          expires_at: string;
          status: OfferStatus;
        };
        Insert: never;
        Update: never;
        Relationships: [
          {
            foreignKeyName: 'pickup_offers_request_id_fkey';
            columns: ['request_id'];
            isOneToOne: false;
            referencedRelation: 'pickup_requests';
            referencedColumns: ['id'];
          },
        ];
      };
      batches: {
        Row: {
          id: string;
          request_id: string;
          qr_code: string;
          picked_up_at: string;
          arrived_at: string | null;
          weight_kg: number | null;
          tare_kg: number | null;
          status: BatchStatus;
          updated_at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [
          {
            foreignKeyName: 'batches_request_id_fkey';
            columns: ['request_id'];
            isOneToOne: true;
            referencedRelation: 'pickup_requests';
            referencedColumns: ['id'];
          },
        ];
      };
      recycler_locations: {
        Row: {
          user_id: string;
          location: unknown;
          updated_at: string;
        };
        Insert: {
          user_id: string;
          /** EWKT, e.g. `SRID=4326;POINT(lng lat)`. */
          location: string;
        };
        /** The server always sets updated_at (trigger in 0011). */
        Update: {
          location?: string;
        };
        Relationships: [];
      };
      events: {
        Row: {
          id: number;
          entity: 'bin' | 'pickup_request' | 'pickup_offer' | 'batch';
          entity_id: string;
          type: string;
          actor_id: string | null;
          at: string;
        };
        Insert: never;
        Update: never;
        Relationships: [];
      };
    };
    Views: {
      recycler_nearby_bins: {
        Row: {
          bin_id: string;
          organization_name: string;
          zone_label: string | null;
          bin_label: string;
          fill_level: FillLevel;
          clean_confirmed: boolean;
          approx_distance_m: number;
          updated_at: string;
        };
        Relationships: [];
      };
    };
    Functions: {
      /** One row. `version` only with `saved` (0019). */
      save_bin_state: {
        Args: {
          p_bin_id: string;
          p_fill_level: FillLevel;
          p_clean_confirmed: boolean;
          p_base_version: string;
          p_base_request_id: string | null;
          p_change_id: string;
        };
        Returns: {
          outcome: 'saved' | 'request_active' | 'collected' | 'rejected' | 'changed';
          version: string | null;
        }[];
      };
      /** `collected` also when it was recorded before (0019). */
      collect_pickup: {
        Args: { p_request_id: string; p_qr_code: string };
        Returns: 'collected' | 'wrong_code' | 'overdue' | 'not_active';
      };
      current_user_role: {
        Args: Record<string, never>;
        /** NULL when the user has no profile. */
        Returns: UserRole | null;
      };
      server_time: {
        Args: Record<string, never>;
        Returns: string;
      };
      /** At most one row. */
      get_my_pending_offer: {
        Args: Record<string, never>;
        Returns: {
          offer_id: string;
          expires_at: string;
          approx_distance_m: number | null;
          zone_label: string | null;
        }[];
      };
      process_expired_offers: {
        Args: Record<string, never>;
        /** Offers, pickups and waits closed, plus offers created. */
        Returns: number;
      };
      sync_shift: {
        Args: { p_reopening?: boolean };
        /** Ends a stale shift first (0014). */
        Returns: 'on' | 'off' | 'closed_stale' | 'other_device';
      };
      /** False when the ID or the login session is not valid (0016). */
      register_push_device: {
        Args: { p_installation_id: string };
        Returns: boolean;
      };
      accept_offer: {
        Args: { p_offer_id: string };
        Returns: 'accepted' | 'expired' | 'already_taken';
      };
      decline_offer: {
        Args: { p_offer_id: string };
        Returns: 'declined' | 'expired' | 'already_taken';
      };
      get_my_active_pickup: {
        Args: Record<string, never>;
        Returns: {
          bin_label: string;
          latitude: number | null;
          longitude: number | null;
          organization_name: string;
          request_id: string;
          pickup_deadline: string;
        }[];
      };
      /** At most one row, and only while the caller holds an offer (0013). */
      get_my_waiting_notice: {
        Args: Record<string, never>;
        Returns: {
          approx_distance_m: number;
          zone_label: string | null;
        }[];
      };
      release_pickup: {
        Args: { p_request_id: string };
        Returns: 'released' | 'not_active';
      };
      /** `rejected` also when repeated (0017). */
      reject_pickup: {
        Args: { p_request_id: string; p_reason: ContaminationReason; p_note?: string | null };
        Returns: 'rejected' | 'not_active';
      };
      /** Plant only, oldest first (0018). */
      get_unattended_pickups: {
        Args: Record<string, never>;
        Returns: {
          request_id: string;
          organization_name: string;
          bin_label: string;
          requested_at: string;
          /** Consecutive requests without a recycler. */
          attempts: number;
        }[];
      };
      create_batch_from_qr: {
        Args: { p_qr_code: string };
        /** Id of the new batch. */
        Returns: string;
      };
      receive_batch: {
        Args: { p_batch_id: string; p_weight_kg: number; p_tare_kg?: number | null };
        /** Id of the received batch. */
        Returns: string;
      };
    };
    Enums: {
      user_role: UserRole;
      fill_level: FillLevel;
      request_status: RequestStatus;
      offer_status: OfferStatus;
      batch_status: BatchStatus;
      contamination_reason: ContaminationReason;
    };
    CompositeTypes: Record<string, never>;
  };
};

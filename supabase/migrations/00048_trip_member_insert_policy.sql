-- The insert policy from 00005 also allowed any row whose invited_by was the
-- caller, so a signed-in user could add themselves to any trip, as any role,
-- just by naming themselves as the inviter. Only the owner and editors may add
-- members. Creating a trip and joining by invite go through SECURITY DEFINER
-- functions (handle_new_trip, join_trip_via_invite) and don't use this policy.

ALTER POLICY "Editors can add members"
    ON public.trip_members
    WITH CHECK (
        public.get_trip_member_role(trip_id, auth.uid()) IN ('owner', 'editor')
    );

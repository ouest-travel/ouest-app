-- Receipts are stored at `<trip_id>/<expense_id>.jpg`. The policies from 00018
-- checked only the bucket, so any signed-in user could list, replace or delete
-- any trip's receipts. Limit them the way 00033 did for journal and gallery
-- photos, and match expenses: members read, the owner and editors write.
--
-- The bucket stays public, because released versions of the app show receipts
-- through their public link. Someone who already has a link can still open it.

DROP POLICY IF EXISTS "Authenticated users can upload receipts" ON storage.objects;
DROP POLICY IF EXISTS "Public read access for receipts" ON storage.objects;
DROP POLICY IF EXISTS "Users can update own receipts" ON storage.objects;
DROP POLICY IF EXISTS "Users can delete own receipts" ON storage.objects;
DROP POLICY IF EXISTS "Trip members can view receipts" ON storage.objects;
DROP POLICY IF EXISTS "Trip editors can upload receipts" ON storage.objects;
DROP POLICY IF EXISTS "Trip editors can update receipts" ON storage.objects;
DROP POLICY IF EXISTS "Trip editors can delete receipts" ON storage.objects;

-- CASE keeps the uuid cast away from other buckets' paths.
CREATE POLICY "Trip members can view receipts"
    ON storage.objects FOR SELECT TO authenticated
    USING (CASE WHEN bucket_id = 'expense-receipts'
        THEN public.is_trip_member(((storage.foldername(name))[1])::uuid, auth.uid())
        ELSE false END);

CREATE POLICY "Trip editors can upload receipts"
    ON storage.objects FOR INSERT TO authenticated
    WITH CHECK (CASE WHEN bucket_id = 'expense-receipts'
        THEN public.get_trip_member_role(((storage.foldername(name))[1])::uuid, auth.uid()) IN ('owner', 'editor')
        ELSE false END);

CREATE POLICY "Trip editors can update receipts"
    ON storage.objects FOR UPDATE TO authenticated
    USING (CASE WHEN bucket_id = 'expense-receipts'
        THEN public.get_trip_member_role(((storage.foldername(name))[1])::uuid, auth.uid()) IN ('owner', 'editor')
        ELSE false END);

CREATE POLICY "Trip editors can delete receipts"
    ON storage.objects FOR DELETE TO authenticated
    USING (CASE WHEN bucket_id = 'expense-receipts'
        THEN public.get_trip_member_role(((storage.foldername(name))[1])::uuid, auth.uid()) IN ('owner', 'editor')
        ELSE false END);

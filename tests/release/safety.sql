DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM public.tally_bridge_users) OR
 EXISTS (SELECT 1 FROM public.distribution_posting_settings WHERE automatic_enabled OR cashbank_enabled OR pilot_collection_id IS NOT NULL OR pilot_bridge_user_id IS NOT NULL) OR
 EXISTS (SELECT 1 FROM public.party_ledger_settings WHERE create_enabled) OR
 EXISTS (SELECT 1 FROM cron.job WHERE active) THEN
  RAISE EXCEPTION 'Disposable stack safety invariant violated';
 END IF;
 RAISE NOTICE 'PASS zero Bridge users, no posting enabled, no active cron job';
END $$;

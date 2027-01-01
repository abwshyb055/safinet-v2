-- SafiNet v2 — 010: isolate sale-card references from POS accounts.
-- Additive security migration. Review and test on a disposable Supabase project first.
begin;

alter table public.sale_cards enable row level security;

-- POS needs sale totals and quantities from public.sales, not card identifiers.
-- Only the owning agent and administrators may inspect sale_cards references.
drop policy if exists sale_cards_read_scope on public.sale_cards;
drop policy if exists sale_cards_read_agent_admin on public.sale_cards;
create policy sale_cards_read_agent_admin
  on public.sale_cards
  for select
  to authenticated
  using (
    public.is_admin()
    or exists (
      select 1
      from public.sales s
      where s.id = sale_cards.sale_id
        and s.agent_id = auth.uid()
    )
  );

commit;

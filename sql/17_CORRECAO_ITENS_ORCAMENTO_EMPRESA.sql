-- Vértice Gestão — vínculo de empresa dos itens de orçamento
-- Compatibiliza registros criados pelo editor seguro com o editor administrativo.
-- Não altera nem remove registros existentes; as políticas atuais já validam a empresa pelo orçamento pai.

begin;

alter table public.orcamento_projetos
  add column if not exists empresa_id uuid;
alter table public.orcamento_mao_obra
  add column if not exists empresa_id uuid;

create or replace function public.preencher_empresa_itens_orcamento_relacionados()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_empresa_id uuid;
begin
  select empresa_id into v_empresa_id
    from public.orcamentos
   where id = new.orcamento_id;

  if v_empresa_id is null then
    raise exception 'Orçamento não encontrado para vincular os itens à empresa.';
  end if;

  new.empresa_id := v_empresa_id;
  return new;
end;
$$;

drop trigger if exists preencher_empresa_orcamento_projetos on public.orcamento_projetos;
create trigger preencher_empresa_orcamento_projetos
before insert on public.orcamento_projetos
for each row execute function public.preencher_empresa_itens_orcamento_relacionados();

drop trigger if exists preencher_empresa_orcamento_mao_obra on public.orcamento_mao_obra;
create trigger preencher_empresa_orcamento_mao_obra
before insert on public.orcamento_mao_obra
for each row execute function public.preencher_empresa_itens_orcamento_relacionados();

insert into public.sistema_migrations(versao, descricao)
values (
  '17-vinculo-empresa-itens-orcamento',
  'Adiciona vínculo de empresa automático em projetos e mão de obra de orçamentos'
)
on conflict (versao) do nothing;

commit;

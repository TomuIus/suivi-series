-- =====================================================================
-- Canapilou — durée réelle de chaque épisode (décisions 126 et 128)
--
-- ORDRE DE MISE EN LIGNE (important) :
--   1. Exécuter CE fichier dans l'éditeur SQL de Supabase (tableau de
--      bord > SQL Editor), après tous les fichiers précédents. Il ne
--      change rien de visible : la nouvelle table est vide, la vue
--      « ma_liste » prend alors la moyenne de la saison, comme avant.
--   2. Déployer la nouvelle version de la fonction « tmdb » (elle
--      remplit la table quand elle ajoute ou met à jour une fiche).
--   3. Exécuter ENSUITE 20261130120100_recalculer_durees.sql : le site
--      et l'appli referont alors toutes les fiches à la prochaine
--      ouverture de « Ma liste ».
-- Le site et l'appli n'ont rien à changer : les colonnes de « ma_liste »
-- restent les mêmes.
--
-- Pourquoi : jusqu'ici, chaque épisode comptait pour la durée moyenne de
-- sa saison (décision 31), et tous les spéciaux d'une série pour une
-- seule moyenne (décision 32). Depuis le 30/11/2026, un point vaut une
-- minute (décisions 124 et 125) : la précision compte davantage. La
-- fonction « tmdb » reçoit déjà de TMDB la durée de chaque épisode pour
-- calculer les moyennes ; elle l'enregistre désormais (aucune requête
-- TMDB de plus). Entorse acceptée à la décision 12 (aucun détail
-- d'épisode enregistré) : ces durées sont remplacées à chaque mise à
-- jour de la fiche (décision 42), donc gardées moins de 6 mois, comme le
-- demandent les conditions de TMDB.
--
-- Licence : AGPL-3.0 (voir le fichier LICENSE à la racine du dépôt).
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. La table « durees_episodes » : une ligne par épisode dont TMDB donne
--    une durée valable (1 à 599 minutes, même limite que les moyennes).
--    Un épisode absent de la table compte pour la moyenne de sa saison.
--    Saison 0 = épisodes spéciaux.
--    « on delete cascade » : les lignes partent avec la série quand le
--    catalogue est nettoyé (décision 42).
-- ---------------------------------------------------------------------
create table public.durees_episodes (
  serie_id bigint  not null references public.series (id) on delete cascade,
  saison   integer not null check (saison >= 0),
  episode  integer not null check (episode >= 0),
  duree    integer not null check (duree > 0 and duree < 600),  -- minutes
  primary key (serie_id, saison, episode)
);

-- Droits : comme pour « saisons ». Rien pour « anon » ; lecture pour les
-- utilisateurs connectés (la vue « ma_liste » lit la table avec leurs
-- droits) ; écriture réservée à la fonction « tmdb » (« service_role »).
-- Tout retirer d'abord, au cas où des droits par défaut auraient été
-- donnés à la création de la table.
revoke all on public.durees_episodes from public, anon, authenticated, service_role;
grant select on public.durees_episodes to authenticated;
grant select, insert, update, delete on public.durees_episodes to service_role;

-- Sécurité ligne par ligne : lisible par tout utilisateur connecté (ces
-- durées viennent de TMDB, elles ne disent rien de personne).
alter table public.durees_episodes enable row level security;

create policy "Lecture des durées par les utilisateurs connectés"
  on public.durees_episodes for select to authenticated
  using (true);


-- ---------------------------------------------------------------------
-- 2. La vue « ma_liste » : MÊMES colonnes, dans le même ordre. Seule
--    change la durée d'un épisode : sa durée réelle si elle est connue,
--    sinon la moyenne de sa saison (lignes marquées « NOUVEAU »). Le reste
--    est identique à 20261119220000_fiches_tmdb.sql.
-- ---------------------------------------------------------------------
create or replace view public.ma_liste
with (security_invoker = true)
as
select
  su.serie_id,
  se.tmdb_id,
  se.titre,
  se.affiche_chemin,
  se.statut_diffusion,
  su.statut_manuel,
  coalesce(
    su.statut_manuel,
    case
      when calc.nb_vus = 0               then 'a_voir'
      when calc.nb_vus < calc.nb_diffuses then 'en_cours'
      when se.statut_diffusion in ('Ended', 'Canceled') then 'termine'
      else 'a_jour'
    end
  ) as statut,
  calc.nb_diffuses,
  calc.nb_vus,
  calc.prochaine_saison,
  calc.prochain_episode,
  greatest(
    su.ajoute_le,
    (select max(v.vu_le)
       from public.episodes_vus v
      where v.utilisateur_id = su.utilisateur_id
        and v.serie_id = su.serie_id)
  ) as derniere_activite,
  su.categorie_manuelle,
  se.est_anime as anime_detecte,
  coalesce(
    case su.categorie_manuelle when 'anime' then true when 'serie' then false end,
    se.est_anime,
    false
  ) as est_anime,
  calc.minutes_vues + spec.minutes          as minutes_vues,       -- spéciaux cochés compris
  calc.nb_vus_sans_duree + spec.sans_duree  as nb_vus_sans_duree,  -- spéciaux cochés compris
  (se.durees_maj_le is null) as durees_a_calculer,
  spec.nb_vus as nb_speciaux_vus,
  (se.fiche_maj_le < now() - interval '5 months') as fiche_a_rafraichir
from public.suivis su
join public.series se on se.id = su.serie_id
cross join lateral (
  select
    count(*)::integer                           as nb_diffuses,
    (count(*) filter (where d.vu))::integer     as nb_vus,
    (array_agg(d.saison  order by d.saison, d.episode) filter (where not d.vu))[1] as prochaine_saison,
    (array_agg(d.episode order by d.saison, d.episode) filter (where not d.vu))[1] as prochain_episode,
    coalesce(sum(d.duree) filter (where d.vu), 0)::integer                 as minutes_vues,
    (count(*) filter (where d.vu and d.duree is null))::integer            as nb_vus_sans_duree
  from (
    select
      sa.numero as saison,
      e.episode,
      coalesce(de.duree, sa.duree_moyenne) as duree,  -- NOUVEAU (avant : sa.duree_moyenne)
      exists (
        select 1
          from public.episodes_vus v
         where v.utilisateur_id = su.utilisateur_id
           and v.serie_id = su.serie_id
           and v.saison = sa.numero
           and v.episode = e.episode
      ) as vu
    from public.saisons sa
    cross join lateral generate_series(1, sa.nb_episodes) as e(episode)
    -- NOUVEAU : durée réelle de l'épisode, s'il y en a une.
    left join public.durees_episodes de
      on de.serie_id = sa.serie_id
     and de.saison = sa.numero
     and de.episode = e.episode
    where sa.serie_id = su.serie_id
      and sa.numero >= 1
      and (
        se.statut_diffusion in ('Ended', 'Canceled')
        or sa.numero < se.derniere_saison_diffusee
        or (sa.numero = se.derniere_saison_diffusee
            and e.episode <= se.dernier_episode_diffuse)
      )
  ) d
) calc
-- Épisodes spéciaux (saison 0) cochés : tous ceux que l'utilisateur a
-- cochés comptent (pas de notion « déjà sorti » pour les spéciaux).
cross join lateral (
  select
    count(*)::integer                                                         as nb_vus,
    coalesce(sum(coalesce(de0.duree, s0.duree_moyenne)), 0)::integer          as minutes,     -- NOUVEAU
    (count(*) filter (where coalesce(de0.duree, s0.duree_moyenne) is null))::integer as sans_duree  -- NOUVEAU
  from public.episodes_vus v
  left join public.saisons s0
    on s0.serie_id = v.serie_id
   and s0.numero = 0
  -- NOUVEAU : durée réelle du spécial, s'il y en a une.
  left join public.durees_episodes de0
    on de0.serie_id = v.serie_id
   and de0.saison = 0
   and de0.episode = v.episode
  where v.utilisateur_id = su.utilisateur_id
    and v.serie_id = su.serie_id
    and v.saison = 0
) spec;

-- Les droits déjà donnés sur la vue (lecture pour « authenticated », rien
-- pour « anon ») et l'option security_invoker sont conservés.

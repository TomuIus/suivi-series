-- =====================================================================
-- Canapilou — nouveau barème des points : au temps regardé
-- (décisions 124, 125 et 127)
--
-- À exécuter UNE SEULE FOIS dans l'éditeur SQL de Supabase
-- (tableau de bord > SQL Editor), après tous les fichiers précédents.
-- Rien d'autre à faire : le site et l'appli lisent la vue
-- « ma_progression », dont les colonnes ne changent pas. Points, niveau
-- et rang changent tout de suite, sur le site comme dans l'appli.
--
-- Pourquoi (remarque de l'utilisateur du 29/11/2026) : un épisode de
-- 7 min et un épisode d'une heure rapportaient autant de points.
--
-- Ancien barème (décisions 33 et 36) : 1 point par épisode coché,
-- + 20 points par titre terminé ; chaque niveau coûtait 10 points de
-- plus que le précédent, 100 au plus.
--
-- Nouveau barème : tout est multiplié par 20 pour n'avoir que des
-- nombres entiers (décision 125), ce qui revient à « 1 point pour
-- 20 minutes » avec l'ancien coût des niveaux :
--   - 1 point par minute vue (même total que la tuile « Temps passé » du
--     Profil : durée moyenne de la saison, spéciaux cochés compris) ;
--   - 20 points par épisode coché dont la durée est inconnue
--     (décision 127 ; ces épisodes restent hors du « Temps passé ») ;
--   - 400 points par titre au statut « Terminé » (20 × 20) ;
--   - chaque niveau coûte 200 points de plus que le précédent (10 × 20),
--     2 000 au plus (100 × 20).
-- Les rangs dépendent des niveaux : ils ne changent pas. Les badges ne
-- changent pas non plus.
--
-- Ce fichier refait les deux « create or replace » concernés de
-- 20261120010000_progression.sql (fonction « seuil_niveau » et vue
-- « ma_progression ») ; « niveau_pour » ne change pas. Seules les
-- lignes marquées « NOUVEAU » diffèrent de ce fichier.
-- Toutes les valeurs sont à revoir après des tests.
--
-- Licence : AGPL-3.0 (voir le fichier LICENSE à la racine du dépôt).
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. Coût des niveaux (décisions 36 et 125).
--
--    Chaque niveau coûte 200 points de plus que le précédent (200, 400,
--    600…), mais jamais plus de 2 000. Points nécessaires, au total,
--    pour atteindre le niveau n :
--      niveau 1 = 0, niveau 2 = 200, niveau 3 = 600… niveau 11 = 11 000,
--      puis 2 000 de plus par niveau (niveau 12 = 13 000…).
--    Exactement 20 fois les anciens seuils.
-- ---------------------------------------------------------------------
create or replace function public.seuil_niveau(n integer)
returns bigint
language sql
immutable
set search_path = ''
as $$
  select case
    -- Tant que le coût augmente : 200 + 400 + … + 200 × (n − 1).
    when n - 1 <= c.niveaux_croissants
      then (c.palier * n::bigint * (n - 1)) / 2
    -- Ensuite : seuil du dernier niveau « croissant », + 2 000 par niveau.
    else (c.palier * c.niveaux_croissants::bigint * (c.niveaux_croissants + 1)) / 2
         + c.cout_max * (n::bigint - 1 - c.niveaux_croissants)
  end
  from (
    select
      200         as palier,              -- NOUVEAU (avant : 10) hausse du coût à chaque niveau
      2000        as cout_max,            -- NOUVEAU (avant : 100) coût maximal d'un niveau
      2000 / 200  as niveaux_croissants   -- = cout_max / palier (toujours 10)
  ) c;
$$;


-- ---------------------------------------------------------------------
-- 2. La vue « ma_progression » : mêmes colonnes qu'avant (voir
--    20261120010000_progression.sql pour leur description).
-- ---------------------------------------------------------------------
create or replace view public.ma_progression
with (security_invoker = true)
as
with
-- Barème des points (décisions 124, 125 et 127). NOUVEAU.
bareme (points_par_minute, points_episode_sans_duree, bonus_titre_termine) as (
  values (1, 20, 400)
),

-- Rangs (décision 43) : un rang commence au niveau indiqué.
rangs (numero, niveau_min, nom) as (
  values
    ( 1,   1, 'Touriste du salon'),
    ( 2,   3, 'Fan du dimanche'),
    ( 3,   5, 'Adepte du plaid'),
    ( 4,   8, 'Fidèle des coussins'),
    ( 5,  12, 'As de la télécommande'),
    ( 6,  17, 'Sentinelle du pop-corn'),
    ( 7,  25, 'Pro du marathon'),
    ( 8,  35, 'Pilier du canapé'),
    ( 9,  50, 'Institution du salon'),
    (10,  70, 'Légende du canapé'),
    (11, 100, 'Canapilou d''or')
),

-- Badges (décision 43). « mesure » dit quel total de la partie
-- « totaux » est comparé au seuil. Temps passé : seuils en minutes
-- (24 h = 1 440 min).
badges_def (ordre, code, famille, palier, nom, condition, icone, unite, mesure, seuil) as (
  values
    ( 1, 'temps_bronze',    'temps',  'bronze',  'Temps passé',      '24 h devant l''écran',     'clock',        'minutes', 'minutes_vues',      1440),
    ( 2, 'temps_argent',    'temps',  'argent',  'Temps passé',      '100 h devant l''écran',    'clock',        'minutes', 'minutes_vues',      6000),
    ( 3, 'temps_or',        'temps',  'or',      'Temps passé',      '500 h devant l''écran',    'clock',        'minutes', 'minutes_vues',     30000),
    ( 4, 'temps_platine',   'temps',  'platine', 'Temps passé',      '1 000 h devant l''écran',  'clock',        'minutes', 'minutes_vues',     60000),
    ( 5, 'series_bronze',   'series', 'bronze',  'Séries terminées', '1 série terminée',         'device-tv',    'titres',  'series_terminees',     1),
    ( 6, 'series_argent',   'series', 'argent',  'Séries terminées', '5 séries terminées',       'device-tv',    'titres',  'series_terminees',     5),
    ( 7, 'series_or',       'series', 'or',      'Séries terminées', '20 séries terminées',      'device-tv',    'titres',  'series_terminees',    20),
    ( 8, 'series_platine',  'series', 'platine', 'Séries terminées', '50 séries terminées',      'device-tv',    'titres',  'series_terminees',    50),
    ( 9, 'animes_bronze',   'animes', 'bronze',  'Animés terminés',  '1 animé terminé',          'sparkles',     'titres',  'animes_termines',      1),
    (10, 'animes_argent',   'animes', 'argent',  'Animés terminés',  '5 animés terminés',        'sparkles',     'titres',  'animes_termines',      5),
    (11, 'animes_or',       'animes', 'or',      'Animés terminés',  '20 animés terminés',       'sparkles',     'titres',  'animes_termines',     20),
    (12, 'animes_platine',  'animes', 'platine', 'Animés terminés',  '50 animés terminés',       'sparkles',     'titres',  'animes_termines',     50),
    (13, 'premier_episode', 'defis',  null,      'Premier épisode',  'Avoir coché un premier épisode',              'player-play',  'episodes', 'episodes_coches',     1),
    (14, 'longue_haleine',  'defis',  null,      'Longue haleine',   '100 épisodes vus d''un même titre',           'run',          'episodes', 'max_episodes_titre', 100),
    (15, 'increvable',      'defis',  null,      'Increvable',       '500 épisodes vus d''un même titre',           'flame',        'episodes', 'max_episodes_titre', 500),
    (16, 'grande_saga',     'defis',  null,      'Grande saga',      'Avoir terminé un titre d''au moins 5 saisons', 'books',        'saisons',  'max_saisons_termine',  5),
    (17, 'deux_mondes',     'defis',  null,      'Deux mondes',      'Avoir terminé au moins une série et un animé', 'world',        'mondes',   'mondes_termines',      2),
    (18, 'coulisses',       'defis',  null,      'Les coulisses',    '10 épisodes spéciaux vus',                    'movie',        'episodes', 'speciaux_vus',        10)
),

-- Totaux de la personne connectée (une seule ligne, même liste vide).
totaux as (
  select
    coalesce(sum(l.nb_vus + l.nb_speciaux_vus), 0)::integer                     as episodes_coches,
    (count(*) filter (where l.statut = 'termine'))::integer                     as titres_termines,
    (count(*) filter (where l.statut = 'termine' and not l.est_anime))::integer as series_terminees,
    (count(*) filter (where l.statut = 'termine' and l.est_anime))::integer     as animes_termines,
    coalesce(sum(l.minutes_vues), 0)::integer                                   as minutes_vues,
    -- NOUVEAU : épisodes cochés sans durée connue (spéciaux compris). Ce
    -- sont les épisodes de « episodes_coches » absents de « minutes_vues ».
    coalesce(sum(l.nb_vus_sans_duree), 0)::integer                              as episodes_sans_duree,
    -- Le plus d'épisodes vus sur un même titre (spéciaux exclus).
    coalesce(max(l.nb_vus), 0)::integer                                         as max_episodes_titre,
    coalesce(sum(l.nb_speciaux_vus), 0)::integer                                as speciaux_vus,
    -- Le plus de saisons (hors spéciaux, saisons non vides) d'un titre terminé.
    coalesce(max(sa.nb_saisons) filter (where l.statut = 'termine'), 0)::integer as max_saisons_termine
  from public.ma_liste l
  left join lateral (
    select count(*)::integer as nb_saisons
      from public.saisons s
     where s.serie_id = l.serie_id
       and s.numero >= 1
       and s.nb_episodes > 0
  ) sa on true
),

-- Points et niveau.
calcul as (
  select
    t.*,
    -- Une série ET un animé terminés = 2 « mondes » (défi « Deux mondes »).
    ((t.series_terminees > 0)::integer + (t.animes_termines > 0)::integer) as mondes_termines,
    -- NOUVEAU : minutes vues + épisodes sans durée + titres terminés.
    (b.points_par_minute * t.minutes_vues
      + b.points_episode_sans_duree * t.episodes_sans_duree
      + b.bonus_titre_termine * t.titres_termines)::integer               as points
  from totaux t
  cross join bareme b
)

select
  c.points,
  public.niveau_pour(c.points)                                  as niveau,
  public.seuil_niveau(public.niveau_pour(c.points))::integer     as points_niveau,
  public.seuil_niveau(public.niveau_pour(c.points) + 1)::integer as points_niveau_suivant,
  r.numero      as rang_numero,
  r.nom         as rang,
  rs.nom        as rang_suivant,
  rs.niveau_min as niveau_rang_suivant,
  (
    select jsonb_agg(
             jsonb_build_object(
               'code',      d.code,
               'famille',   d.famille,
               'palier',    d.palier,
               'nom',       d.nom,
               'condition', d.condition,
               'icone',     d.icone,
               'unite',     d.unite,
               'valeur',    v.valeur,
               'seuil',     d.seuil,
               'obtenu',    v.valeur >= d.seuil
             )
             order by d.ordre
           )
      from badges_def d
      cross join lateral (
        select case d.mesure
                 when 'minutes_vues'        then c.minutes_vues
                 when 'series_terminees'    then c.series_terminees
                 when 'animes_termines'     then c.animes_termines
                 when 'episodes_coches'     then c.episodes_coches
                 when 'max_episodes_titre'  then c.max_episodes_titre
                 when 'max_saisons_termine' then c.max_saisons_termine
                 when 'mondes_termines'     then c.mondes_termines
                 when 'speciaux_vus'        then c.speciaux_vus
               end as valeur
      ) v
  ) as badges
from calcul c
-- Rang atteint : le dernier dont le niveau de départ est atteint.
cross join lateral (
  select rg.numero, rg.nom
    from rangs rg
   where rg.niveau_min <= public.niveau_pour(c.points)
   order by rg.niveau_min desc
   limit 1
) r
-- Rang suivant (aucun au dernier rang).
left join lateral (
  select rg.nom, rg.niveau_min
    from rangs rg
   where rg.niveau_min > public.niveau_pour(c.points)
   order by rg.niveau_min
   limit 1
) rs on true;


-- ---------------------------------------------------------------------
-- 3. Droits : inchangés (« create or replace » les conserve). Remis
--    quand même, par précaution, comme dans 20261120010000_progression.sql.
-- ---------------------------------------------------------------------
revoke all on public.ma_progression from public, anon, authenticated;
grant select on public.ma_progression to authenticated;

revoke execute on function public.seuil_niveau(integer) from public, anon;
grant execute on function public.seuil_niveau(integer) to authenticated;

-- Schéma PostgreSQL / PostGIS du backend de détection de fuites (campus UPC)
-- Généré à partir du MLD. Version 1.0, 30 novembre 2026.
CREATE EXTENSION IF NOT EXISTS postgis;

-- Zone géographique supervisée (le campus UPC).
CREATE TABLE site (
  id_site               SERIAL                  PRIMARY KEY,
  nom_site              VARCHAR(100)            NOT NULL,
  description           TEXT,
  perimetre             geometry(Polygon,4326)
);

-- Compte d’accès à l’API et au WebGIS.
CREATE TABLE utilisateur (
  id_utilisateur        SERIAL                  PRIMARY KEY,
  nom                   VARCHAR(100)            NOT NULL,
  email                 VARCHAR(150)            NOT NULL UNIQUE,
  mot_de_passe_hash     VARCHAR(255)            NOT NULL,
  role                  VARCHAR(20)             NOT NULL CHECK (role IN ('admin','operateur','technicien','lecteur')),
  actif                 BOOLEAN                 NOT NULL DEFAULT TRUE
);

-- Nœud de mesure ESP32 installé sur le réseau (N01 à N04).
CREATE TABLE noeud (
  id_noeud              SERIAL                  PRIMARY KEY,
  code_noeud            VARCHAR(10)             NOT NULL UNIQUE,
  nom_noeud             VARCHAR(100),
  role_noeud            VARCHAR(20)             NOT NULL CHECK (role_noeud IN ('compteur','jonction','branche')),
  position              geometry(Point,4326)    NOT NULL,
  statut                VARCHAR(15)             NOT NULL DEFAULT 'actif' CHECK (statut IN ('actif','silencieux','maintenance','hors_service')),
  date_installation     DATE,
  id_site               INTEGER                 NOT NULL REFERENCES site(id_site)
);

-- Capteur de débit ou de pression raccordé à un nœud.
CREATE TABLE capteur (
  id_capteur            SERIAL                  PRIMARY KEY,
  type_mesure           VARCHAR(10)             NOT NULL CHECK (type_mesure IN ('debit','pression')),
  modele                VARCHAR(50),
  unite                 VARCHAR(10)             NOT NULL,
  date_calibration      DATE,
  id_noeud              INTEGER                 NOT NULL REFERENCES noeud(id_noeud)
);

-- Canalisation entre deux nœuds (segment surveillé).
CREATE TABLE troncon (
  id_troncon            SERIAL                  PRIMARY KEY,
  code_troncon          VARCHAR(10)             NOT NULL UNIQUE,
  nom_troncon           VARCHAR(100),
  diametre_mm           INTEGER                 CHECK (diametre_mm > 0),
  materiau              VARCHAR(30),
  longueur_m            NUMERIC(8,2)            CHECK (longueur_m > 0),
  trace                 geometry(LineString,4326)NOT NULL,
  id_noeud_amont        INTEGER                 NOT NULL REFERENCES noeud(id_noeud),
  id_noeud_aval         INTEGER                 NOT NULL REFERENCES noeud(id_noeud)
);

-- Mesure horodatée d’un capteur (débit ou pression), table à fort volume.
CREATE TABLE mesure (
  id_mesure             BIGSERIAL               PRIMARY KEY,
  horodatage            TIMESTAMPTZ             NOT NULL,
  valeur                DOUBLE PRECISION        NOT NULL,
  qualite               SMALLINT                NOT NULL DEFAULT 0 CHECK (qualite IN (0,1,2)),
  id_capteur            INTEGER                 NOT NULL REFERENCES capteur(id_capteur)
);

-- Télémétrie de santé d’un nœud (batterie, signal GSM).
CREATE TABLE etat_noeud (
  id_etat               BIGSERIAL               PRIMARY KEY,
  horodatage            TIMESTAMPTZ             NOT NULL,
  tension_batterie      NUMERIC(4,2),
  rssi_dbm              SMALLINT,
  id_noeud              INTEGER                 NOT NULL REFERENCES noeud(id_noeud)
);

-- Résultat du bilan de Kirchhoff calculé à une jonction.
CREATE TABLE bilan (
  id_bilan              BIGSERIAL               PRIMARY KEY,
  horodatage            TIMESTAMPTZ             NOT NULL,
  q_entree              NUMERIC(8,3)            NOT NULL,
  q_sorties             NUMERIC(8,3)            NOT NULL,
  delta_q               NUMERIC(8,3)            NOT NULL,
  seuil                 NUMERIC(6,2)            NOT NULL DEFAULT 1.5,
  depasse               BOOLEAN                 NOT NULL,
  id_noeud              INTEGER                 NOT NULL REFERENCES noeud(id_noeud)
);

-- Version d’un modèle d’apprentissage entraîné.
CREATE TABLE modele_ml (
  id_modele             SERIAL                  PRIMARY KEY,
  nom_modele            VARCHAR(80)             NOT NULL,
  algorithme            VARCHAR(40)             NOT NULL,
  version               VARCHAR(20)             NOT NULL,
  date_entrainement     TIMESTAMPTZ,
  jeu_donnees           VARCHAR(150),
  metriques             JSONB,
  actif                 BOOLEAN                 NOT NULL DEFAULT FALSE
);

-- Score de fuite calculé par un modèle pour un tronçon.
CREATE TABLE prediction (
  id_prediction         BIGSERIAL               PRIMARY KEY,
  horodatage            TIMESTAMPTZ             NOT NULL,
  score                 NUMERIC(4,3)            NOT NULL CHECK (score BETWEEN 0 AND 1),
  etiquette             VARCHAR(10)             NOT NULL CHECK (etiquette IN ('normal','fuite')),
  id_modele             INTEGER                 NOT NULL REFERENCES modele_ml(id_modele),
  id_troncon            INTEGER                 NOT NULL REFERENCES troncon(id_troncon)
);

-- Alerte de fuite et son cycle de vie (ouverte, acquittée, clôturée).
CREATE TABLE alerte (
  id_alerte             BIGSERIAL               PRIMARY KEY,
  type_alerte           VARCHAR(20)             NOT NULL DEFAULT 'fuite' CHECK (type_alerte IN ('fuite','anomalie_ml')),
  niveau                VARCHAR(15)             NOT NULL CHECK (niveau IN ('avertissement','critique')),
  statut                VARCHAR(10)             NOT NULL DEFAULT 'ouverte' CHECK (statut IN ('ouverte','acquittee','cloturee')),
  methode               VARCHAR(10)             NOT NULL CHECK (methode IN ('regles','ml','mixte')),
  date_detection        TIMESTAMPTZ             NOT NULL,
  date_acquittement     TIMESTAMPTZ,
  date_cloture          TIMESTAMPTZ,
  delta_q               NUMERIC(8,3),
  confiance             NUMERIC(4,3)            CHECK (confiance BETWEEN 0 AND 1),
  position_estimee      geometry(Point,4326),
  id_troncon            INTEGER                 NOT NULL REFERENCES troncon(id_troncon),
  id_utilisateur_acquit INTEGER                 REFERENCES utilisateur(id_utilisateur),
  id_prediction         BIGINT                  REFERENCES prediction(id_prediction)
);

-- Association alerte–mesure : mesures ayant justifié une alerte.
CREATE TABLE justifier (
  id_alerte             BIGINT                  NOT NULL REFERENCES alerte(id_alerte) ON DELETE CASCADE,
  id_mesure             BIGINT                  NOT NULL REFERENCES mesure(id_mesure),
  role_mesure           VARCHAR(20)             NOT NULL DEFAULT 'declencheur' CHECK (role_mesure IN ('declencheur','contexte')),
  PRIMARY KEY (id_alerte, id_mesure)
);

-- Intervention de maintenance déclenchée par une alerte.
CREATE TABLE intervention (
  id_intervention       SERIAL                  PRIMARY KEY,
  date_debut            TIMESTAMPTZ             NOT NULL,
  date_fin              TIMESTAMPTZ,
  description           TEXT,
  resultat              VARCHAR(15)             NOT NULL DEFAULT 'en_cours' CHECK (resultat IN ('en_cours','repare','fausse_alerte')),
  id_alerte             BIGINT                  NOT NULL REFERENCES alerte(id_alerte),
  id_utilisateur        INTEGER                 NOT NULL REFERENCES utilisateur(id_utilisateur)
);

-- Index
CREATE UNIQUE INDEX ux_mesure_capteur_temps ON mesure (id_capteur, horodatage);
CREATE INDEX ix_mesure_temps ON mesure (horodatage DESC);
CREATE INDEX ix_etat_noeud_temps ON etat_noeud (id_noeud, horodatage DESC);
CREATE INDEX ix_bilan_temps ON bilan (id_noeud, horodatage DESC);
CREATE INDEX ix_prediction_temps ON prediction (id_troncon, horodatage DESC);
CREATE INDEX ix_alerte_statut ON alerte (statut, date_detection DESC);
CREATE INDEX ix_alerte_troncon ON alerte (id_troncon);
CREATE UNIQUE INDEX ux_modele_actif ON modele_ml (actif) WHERE actif;
CREATE INDEX gx_noeud_position ON noeud USING GIST (position);
CREATE INDEX gx_troncon_trace ON troncon USING GIST (trace);
CREATE INDEX gx_alerte_position ON alerte USING GIST (position_estimee);

-- Données d’exemple (coordonnées indicatives, à relever sur site)
INSERT INTO site (nom_site, description, perimetre) VALUES
 ('Campus UPC', 'Campus de l’Université Protestante au Congo, Kinshasa',
  ST_GeomFromText('POLYGON((15.3040 -4.3200,15.3070 -4.3200,15.3070 -4.3175,15.3040 -4.3175,15.3040 -4.3200))',4326));
INSERT INTO noeud (code_noeud, nom_noeud, role_noeud, position, id_site) VALUES
 ('N01','Compteur REGIDESO','compteur',ST_SetSRID(ST_MakePoint(15.3045,-4.3195),4326),1),
 ('N02','Jonction UPC','jonction',ST_SetSRID(ST_MakePoint(15.3052,-4.3195),4326),1),
 ('N03','Canalisation A','branche',ST_SetSRID(ST_MakePoint(15.3052,-4.3182),4326),1),
 ('N04','Canalisation B','branche',ST_SetSRID(ST_MakePoint(15.3064,-4.3195),4326),1);
INSERT INTO capteur (type_mesure, modele, unite, id_noeud)
 SELECT t.type_mesure, t.modele, t.unite, n.id_noeud
 FROM noeud n CROSS JOIN (VALUES ('debit','YF-S201','L/min'),('pression','Transducteur 0-1 MPa','kPa')) AS t(type_mesure, modele, unite);
INSERT INTO troncon (code_troncon, nom_troncon, diametre_mm, materiau, longueur_m, trace, id_noeud_amont, id_noeud_aval) VALUES
 ('ADD','Adduction N01 vers N02',50,'PEHD',80,ST_GeomFromText('LINESTRING(15.3045 -4.3195,15.3052 -4.3195)',4326),1,2),
 ('C1','Canalisation A',40,'PEHD',150,ST_GeomFromText('LINESTRING(15.3052 -4.3195,15.3052 -4.3182)',4326),2,3),
 ('C2','Canalisation B',40,'PEHD',130,ST_GeomFromText('LINESTRING(15.3052 -4.3195,15.3064 -4.3195)',4326),2,4);

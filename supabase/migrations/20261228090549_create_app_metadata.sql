CREATE TABLE public.app_metadata (
  id INTEGER PRIMARY KEY,
  app_name TEXT NOT NULL,
  version TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

REVOKE ALL PRIVILEGES ON TABLE public.app_metadata
  FROM PUBLIC, anon, authenticated;

ALTER TABLE public.app_metadata ENABLE ROW LEVEL SECURITY;

INSERT INTO public.app_metadata (id, app_name, version)
VALUES (1, 'CareNest', '0.1.0');

CREATE POLICY read_public_app_metadata
  ON public.app_metadata
  FOR SELECT
  TO anon, authenticated
  USING (id = 1);

GRANT SELECT ON TABLE public.app_metadata TO anon, authenticated;

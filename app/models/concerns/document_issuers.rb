# app/models/concerns/document_issuers.rb
module DocumentIssuers
  LIST = [
    "Office National d’Identification (ONI)",
    "Direction de l’Immigration et de l’Émigration (DIE)",
    "Archives Nationales d’Haïti (ANH)",
    "Bureau de l’État Civil",
    "Direction Générale des Impôts (DGI)",
    "Direction Centrale de la Police Judiciaire (DCPJ)",
    "Other"
  ].freeze

  # Who issues each ID type a citizen registers with. The issuer follows
  # from the type, so citizens don't pick it (a passport is never ONI's).
  BY_ID_TYPE = {
    "cin"      => "Office National d’Identification (ONI)",
    "passport" => "Direction de l’Immigration et de l’Émigration (DIE)"
  }.freeze

  def self.for(id_type)
    BY_ID_TYPE[id_type.to_s]
  end
end

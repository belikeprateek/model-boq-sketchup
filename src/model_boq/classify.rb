# Decides what each measured object is: IFC type, then name, tag, parent,
# material and finally shape. The source is kept so guesses can be reviewed.
module ModelBOQ
  module Classify
    # Whole things, measured once from their overall size. Contents are not walked.
    ASSEMBLY = %w[door window furniture sanitary light ignore].freeze

    RULES = [
      ['ignore', /\b(tree|plant|shrub|people|person|human|man|woman|car|vehicle|scale figure|terrain|context|north arrow|entourage)s?\b/],
      ['window', /\b(window|ventilator|casement|fenetre|win)s?\b|\bw\d+\b/],
      ['toughened_door', /\b(glass|toughened) doors?\b/],
      ['door', /\bdoors?\b|\bd\d+\b/],
      ['sanitary', /\b(toilet|wc|ewc|basin|sink|shower|bathtub|urinal|tap|faucet)s?\b/],
      ['furniture', /\b(furniture|sofa|chair|table|bed|wardrobe|cabinet|desk|shelf|shelves|almirah)s?\b/],
      ['light', /\b(light|lamp|luminaire|fan|chandelier)s?\b/],
      ['pcc', /\b(pcc|lean concrete|blinding)\b/],
      ['footing', /\b(footing|foundation|raft|pile cap|pilecap)s?\b/],
      ['stair', /\b(stair|staircase|stairway|step)s?\b/],
      ['railing', /\b(railing|handrail|baluster|balustrade)s?\b/],
      ['curtain', /\b(curtain wall|acp|cladding|facade)s?\b/],
      ['steel', /\b(steel|ismb|ismc|isa|truss|purlin|rafter|girt)s?\b/],
      ['column', /\b(column|pillar|pier|col)s?\b|\bc\d+\b/],
      ['beam', /\b(beam|lintel|girder)s?\b/],
      ['false_ceiling', /\b(false ceiling|gypsum|ceiling)s?\b/],
      ['roof_sheet', /\b(roof sheet|roofing sheet|metal roof|corrugated|gi sheet|precoated)s?\b/],
      ['waterproof', /\b(waterproofing|water proofing|membrane|brick bat)\b/],
      ['paver', /\b(paver|paving)s?\b/],
      ['turf', /\b(grass|turf|lawn)\b/],
      ['wall_tile', /\b(wall tile|dado|wall tiling)s?\b/],
      ['kota', /\bkota\b/],
      ['marble', /\bmarble\b/],
      ['counter', /\b(counter|countertop|platform)s?\b/],
      ['granite', /\bgranite\b/],
      ['wood_floor', /\b(wood(en)? floor(ing)?|parquet|hardwood)\b/],
      ['laminate', /\blaminate\b/],
      ['floor_tile', /\b(tile|tiling|vitrified|ceramic|floor finish|flooring)s?\b/],
      ['rcc_wall', /\b(rcc wall|shear wall|retaining wall|concrete wall|core wall)s?\b/],
      ['wall_aac', /\b(aac|block ?work|block wall|siporex|concrete block)s?\b/],
      ['wall_stone', /\b(stone wall|rubble|stone masonry|ashlar)s?\b/],
      ['wall_ext', /\b(external|exterior|outer|ext|parapet|compound|boundary) walls?\b|\bparapets?\b/],
      ['wall_brick', /\b(wall|brick|brickwork|masonry|partition)s?\b/],
      ['slab', /\b(slab|floor|deck|chajja|landing|roof|terrace|balcony)s?\b/],
      ['glass', /\b(glass|glazing)\b/],
      ['timber', /\b(timber|wood|plywood|teak|sal)\b/]
    ].freeze

    IFC = {
      'IfcWall' => 'wall_brick', 'IfcWallStandardCase' => 'wall_brick', 'IfcSlab' => 'slab', 'IfcRoof' => 'slab',
      'IfcColumn' => 'column', 'IfcBeam' => 'beam', 'IfcFooting' => 'footing', 'IfcStair' => 'stair',
      'IfcStairFlight' => 'stair', 'IfcDoor' => 'door', 'IfcWindow' => 'window', 'IfcRailing' => 'railing',
      'IfcCurtainWall' => 'curtain', 'IfcMember' => 'steel', 'IfcFurnishingElement' => 'furniture',
      'IfcFlowTerminal' => 'sanitary'
    }.freeze

    # Materials that describe a finish on a face of something else.
    FINISHES = %w[floor_tile wall_tile kota marble granite wood_floor laminate waterproof].freeze
    # Materials that say what a whole object is made of.
    BODY = %w[wall_aac wall_stone glass steel timber roof_sheet curtain paver turf].freeze
    WALLS = %w[wall_brick wall_ext wall_aac wall_stone rcc_wall].freeze

    module_function

    def normalise(text)
      text.to_s.gsub(/([a-z])([A-Z])/, '\1 \2').downcase.gsub(/[_\-.\/#\[\]()]+/, ' ').gsub(/\s+/, ' ').strip
    end

    # "Ground Floor" is a storey, not a floor slab.
    STOREY = /\b(ground|first|second|third|fourth|fifth|typical|upper|lower|top|basement|stilt|\d+(st|nd|rd|th)?) floors?\b|\bfloor (plan|level)?\s?\d+\b/.freeze

    def by_text(text)
      t = normalise(text).gsub(STOREY, ' ').strip
      return nil if t.empty?
      # SketchUp's automatic names carry no meaning.
      return nil if t =~ /\A(group|component|untagged|layer ?0|default|material)( ?\d+)?\z/
      rule = RULES.find { |_, re| t =~ re }
      rule && rule[0]
    end

    def ifc_type(definition)
      return nil unless definition
      dict = definition.attribute_dictionary('AppliedSchemaTypes')
      return nil unless dict
      hit = nil
      dict.each_pair { |_, v| hit ||= IFC[v.to_s] }
      hit
    end

    # Shape-only guess for solids with no useful name.
    def by_shape(q)
      return nil unless q[:solid]
      a, b, h = q[:dims]
      lo, hi = [a, b].minmax
      return nil if lo <= 0
      return 'slab' if h <= 0.4 && lo >= 0.9
      return 'column' if h >= 1.8 && hi <= 1.2 && lo >= 0.15 && hi / lo <= 4
      return 'beam' if h >= 0.15 && h <= 0.75 && lo >= 0.1 && lo <= 0.6 && hi >= 1.5
      thick = q[:vert] > 0 ? 2.0 * q[:volume] / q[:vert] : 0
      return 'wall_brick' if h >= 0.6 && thick >= 0.05 && thick <= 0.5 && hi / thick >= 3
      nil
    end

    # Returns [type, source].
    def resolve(ctx, material, q)
      return ctx if ctx
      shape = by_shape(q)
      mat = by_text(material)
      thin = !q[:solid] || (q[:face] > 0 && q[:volume] / q[:face] < 0.05)
      if mat
        return [mat, 'Material'] if BODY.include?(mat)
        return [mat, 'Material'] if FINISHES.include?(mat) && thin
        return ['wall_brick', 'Material'] if mat == 'wall_brick' && (shape.nil? || shape == 'wall_brick')
      end
      if shape == 'wall_brick' && normalise(material) =~ /\b(concrete|rcc)\b/
        return ['rcc_wall', 'Material']
      end
      shape ? [shape, 'Shape guess'] : [nil, 'Unassigned']
    end

    def finish_for(material, vertical)
      t = by_text(material)
      return nil unless FINISHES.include?(t)
      return vertical ? 'wall_tile' : 'floor_tile' if t == 'floor_tile' || t == 'wall_tile'
      t
    end
  end
end

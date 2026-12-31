# Turns measured records into bill lines, material needs and checks.
#
# Every line carries a basis:
#   Measured  - straight from model geometry
#   Derived   - from geometry by a fixed rule (formwork, plaster)
#   Allowance - not in the model; an editable rate-of-thumb (steel, excavation)
module ModelBOQ
  module Costing
    TYPES = {
      'footing' => 'RCC footing', 'column' => 'RCC column', 'beam' => 'RCC beam', 'slab' => 'RCC slab',
      'stair' => 'RCC stair', 'rcc_wall' => 'RCC wall', 'pcc' => 'Plain concrete',
      'wall_brick' => 'Brick wall', 'wall_ext' => 'Brick wall, external', 'wall_aac' => 'AAC block wall',
      'wall_stone' => 'Stone wall', 'door' => 'Door', 'window' => 'Window', 'toughened_door' => 'Glass door',
      'glass' => 'Glazing', 'curtain' => 'ACP cladding', 'steel' => 'Structural steel', 'railing' => 'SS railing',
      'timber' => 'Timber', 'roof_sheet' => 'Roofing sheet', 'false_ceiling' => 'False ceiling',
      'waterproof' => 'Waterproofing', 'floor_tile' => 'Vitrified floor tile', 'wall_tile' => 'Wall tile',
      'kota' => 'Kota stone floor', 'granite' => 'Granite floor', 'marble' => 'Marble floor',
      'counter' => 'Granite counter', 'wood_floor' => 'Wooden floor', 'laminate' => 'Laminate floor',
      'paver' => 'Pavers', 'turf' => 'Turf', 'furniture' => 'Furniture', 'sanitary' => 'Sanitary fixture',
      'light' => 'Light or fan', 'ignore' => 'Leave out'
    }.freeze

    # type => [item code, unit measure] for things priced by area or count
    SIMPLE = {
      'toughened_door' => ['GDR', :face], 'glass' => ['GLZ', :face], 'curtain' => ['ACP', :face],
      'roof_sheet' => ['RSH', :plan], 'false_ceiling' => ['FCL', :plan], 'waterproof' => ['WPR', :plan],
      'floor_tile' => ['VIT', :face], 'wall_tile' => ['WTL', :face], 'kota' => ['KOT', :face],
      'granite' => ['GRN', :face], 'marble' => ['MRB', :face], 'counter' => ['CTR', :plan],
      'wood_floor' => ['WDF', :face], 'laminate' => ['LAM', :face], 'paver' => ['PAV', :plan], 'turf' => ['TRF', :plan],
      'furniture' => ['FUR', :count], 'sanitary' => ['SAN', :count], 'light' => ['LGT', :count]
    }.freeze
    VOLUME_TYPES = %w[footing column beam slab stair rcc_wall pcc wall_brick wall_ext wall_aac wall_stone steel railing timber].freeze
    RCC = %w[footing column beam slab stair rcc_wall].freeze

    DEFAULTS = {
      'grade' => 'M25', 'allowances' => true, 'finishes' => true, 'visible_only' => true, 'contingency' => 0.0,
      'excavation_depth' => 1.5, 'working_space' => 0.3, 'pcc_thickness' => 0.1, 'window_kg' => 6.0,
      'steel_footing' => 80.0, 'steel_column' => 160.0, 'steel_beam' => 140.0, 'steel_slab' => 90.0,
      'steel_stair' => 110.0, 'steel_rcc_wall' => 100.0
    }.freeze

    # Typical requirement per unit of work: [material, unit, quantity]. Wastage not included.
    MATERIALS = {
      'PCC' => [['Cement', 'bag', 3.4], ['Sand', 'cum', 0.47], ['Aggregate', 'cum', 0.94]],
      'RCC25F' => [['Cement', 'bag', 6.6], ['Sand', 'cum', 0.45], ['Aggregate', 'cum', 0.90]],
      'RCC25S' => [['Cement', 'bag', 6.6], ['Sand', 'cum', 0.45], ['Aggregate', 'cum', 0.90]],
      'RCC30F' => [['Cement', 'bag', 7.0], ['Sand', 'cum', 0.45], ['Aggregate', 'cum', 0.90]],
      'RCC30S' => [['Cement', 'bag', 7.0], ['Sand', 'cum', 0.45], ['Aggregate', 'cum', 0.90]],
      'TMT' => [['Reinforcement steel', 'kg', 1.0]],
      'BRK' => [['Bricks', 'nos', 494.0], ['Cement', 'bag', 1.25], ['Sand', 'cum', 0.268]],
      'BRH' => [['Bricks', 'nos', 57.0], ['Cement', 'bag', 0.20], ['Sand', 'cum', 0.029]],
      'AAC' => [['AAC blocks', 'cum', 0.98]], 'AACT' => [['AAC blocks', 'cum', 0.95]],
      'STN' => [['Rubble stone', 'cum', 1.0], ['Cement', 'bag', 1.65], ['Sand', 'cum', 0.35]],
      'PL12' => [['Cement', 'bag', 0.072], ['Sand', 'cum', 0.0154]],
      'PLC' => [['Cement', 'bag', 0.073], ['Sand', 'cum', 0.0077]],
      'PUT' => [['Wall putty', 'kg', 1.6]], 'EMU' => [['Interior emulsion', 'litre', 0.16]],
      'EXT' => [['Exterior paint', 'litre', 0.17]],
      'VIT' => [['Vitrified tiles', 'sqm', 1.0], ['Cement', 'bag', 0.19], ['Sand', 'cum', 0.022]],
      'WTL' => [['Wall tiles', 'sqm', 1.0], ['Cement', 'bag', 0.21], ['Sand', 'cum', 0.015]],
      'KOT' => [['Kota stone', 'sqm', 1.0]], 'GRN' => [['Granite', 'sqm', 1.0]], 'MRB' => [['Marble', 'sqm', 1.0]],
      'CTR' => [['Granite', 'sqm', 1.0]], 'WDF' => [['Wood planks', 'sqm', 1.0]], 'LAM' => [['Laminate', 'sqm', 1.0]],
      'GLZ' => [['Glass', 'sqm', 1.0]], 'GDR' => [['Glass', 'sqm', 1.0]], 'ALU' => [['Aluminium sections', 'kg', 1.0]],
      'DOR' => [['Door shutters', 'sqm', 1.0]], 'DFR' => [['Timber', 'cum', 1.0]], 'TIM' => [['Timber', 'cum', 1.0]],
      'STL' => [['Structural steel', 'kg', 1.0]], 'SSR' => [['Stainless steel', 'kg', 1.0]],
      'RSH' => [['Roofing sheet', 'sqm', 1.0]], 'FCL' => [['Gypsum board', 'sqm', 1.0]], 'ACP' => [['ACP sheet', 'sqm', 1.0]],
      'PAV' => [['Pavers', 'sqm', 1.0]], 'TRF' => [['Turf', 'sqm', 1.0]]
    }.freeze

    module_function

    # [[code, quantity, basis], ...] for one record
    def lines_for(r, s)
      type = r[:type]
      return [] if type.nil? || type == 'ignore'
      return [] if VOLUME_TYPES.include?(type) && !r[:solid]
      out = []
      add = lambda { |code, qty, basis| out << [code, qty, basis] if qty > 0 }
      v = r[:volume]
      m30 = s['grade'] == 'M30'
      if RCC.include?(type)
        add.call((m30 ? 'RCC30' : 'RCC25') + (type == 'footing' ? 'F' : 'S'), v, 'Measured')
        case type
        when 'footing' then add.call('FWF', r[:vert], 'Derived')
        when 'column' then add.call('FWC', r[:vert], 'Derived')
        when 'rcc_wall' then add.call('FWW', r[:vert], 'Derived')
        when 'beam' then add.call('FWB', r[:vert] + r[:bottom], 'Derived')
        when 'slab' then add.call('FWS', r[:bottom], 'Derived')
        when 'stair' then add.call('FWT', r[:vert] + r[:bottom], 'Derived')
        end
        if s['allowances']
          add.call('TMT', v * s["steel_#{type}"].to_f, 'Allowance')
          if type == 'footing'
            a, b, = r[:dims]
            w = s['working_space'].to_f
            add.call('EXC', (a + 2 * w) * (b + 2 * w) * s['excavation_depth'].to_f, 'Allowance')
            t = s['pcc_thickness'].to_f
            add.call('PCC', (a + 2 * t) * (b + 2 * t) * t, 'Allowance')
          end
        end
      end
      case type
      when 'pcc' then add.call('PCC', v, 'Measured')
      when 'wall_brick', 'wall_ext', 'wall_aac', 'wall_stone'
        thick = r[:vert] > 0 ? 2.0 * v / r[:vert] : 0.0
        case type
        when 'wall_aac' then add.call(thick < 0.14 ? 'AACT' : 'AAC', v, 'Measured')
        when 'wall_stone' then add.call('STN', v, 'Measured')
        else
          thick <= 0.15 ? add.call('BRH', r[:vert] / 2.0, 'Measured') : add.call('BRK', v, 'Measured')
        end
      when 'steel' then add.call('STL', v * 7850.0, 'Measured')
      when 'railing' then add.call('SSR', v * 7930.0, 'Measured')
      when 'timber' then add.call('TIM', v, 'Measured')
      when 'door'
        add.call('DOR', r[:face], 'Measured')
        if s['allowances']
          w, _, h = r[:dims]
          add.call('DFR', (w + 2 * h) * 0.1 * 0.06, 'Allowance')
        end
      when 'window'
        add.call('GLZ', r[:face], 'Measured')
        add.call('ALU', r[:face] * s['window_kg'].to_f, 'Allowance') if s['allowances']
      end
      if (simple = SIMPLE[type])
        add.call(simple[0], r[simple[1]].to_f, 'Measured')
      end
      finishes(r, s, add) if VOLUME_TYPES.include?(type)
      out
    end

    # Finishes painted on faces are measured; plaster and paint on walls are derived.
    def finishes(r, s, add)
      covered = 0.0
      r[:mats].each do |mat, a|
        { true => a[:vert], false => a[:top] + a[:bottom] }.each do |vertical, area|
          next if area <= 0
          fin = Classify.finish_for(mat, vertical)
          next unless fin
          # A fully tiled slab is tiled on top only.
          area = a[:top] unless vertical || a[:top] <= 0
          next if !vertical && Classify::WALLS.include?(r[:type])
          add.call(SIMPLE[fin][0], area, 'Measured')
          covered += area if vertical
        end
      end
      return unless s['finishes']
      if %w[wall_brick wall_ext wall_aac].include?(r[:type])
        net = [r[:vert] - covered, 0.0].max
        outside = r[:type] == 'wall_ext' ? net / 2.0 : 0.0
        add.call('PL12', net, 'Derived')
        add.call('PUT', net - outside, 'Derived')
        add.call('EMU', net - outside, 'Derived')
        add.call('EXT', outside, 'Derived')
      elsif r[:type] == 'slab'
        add.call('PLC', r[:bottom], 'Derived')
        add.call('PUT', r[:bottom], 'Derived')
        add.call('EMU', r[:bottom], 'Derived')
      end
    end

    def rate_for(item, index, overrides)
      own = overrides[item['code']]
      return [own.to_f, 'Your rate'] if own
      return [nil, 'Rate needed'] if item['rate'].nil? || index.nil?
      [(item['rate'] * index / 100.0).round(2), "CPWD #{item['ref']} x #{format('%g', index)}%"]
    end

    def bill(records, items, settings, index, overrides)
      by_code = {}
      items.each { |i| by_code[i['code']] = i }
      sums = Hash.new(0.0)
      sheet = []
      records.each do |r|
        lines_for(r, settings).each do |code, qty, basis|
          sums[[code, basis]] += qty
          sheet << { 'name' => r[:name], 'tag' => r[:tag], 'type' => TYPES[r[:type]], 'item' => by_code[code]['desc'],
                     'unit' => by_code[code]['unit'], 'qty' => qty.round(4), 'basis' => basis }
        end
      end
      order = {}
      items.each_with_index { |i, n| order[i['code']] = n }
      lines = sums.sort_by { |(code, basis), _| [order[code], basis] }.map do |(code, basis), qty|
        item = by_code[code]
        rate, src = rate_for(item, index, overrides)
        q = qty.round(3)
        { 'code' => code, 'ref' => item['ref'], 'group' => item['group'], 'desc' => item['desc'], 'unit' => item['unit'],
          'qty' => q, 'rate' => rate, 'amount' => rate ? (q * rate).round(2) : nil, 'basis' => basis, 'rate_source' => src }
      end
      total = lines.map { |l| l['amount'] || 0.0 }.inject(0.0, :+).round(2)
      cont = (total * settings['contingency'].to_f / 100.0).round(2)
      basis = Hash.new(0.0)
      lines.each { |l| basis[l['basis']] += l['amount'] || 0.0 }
      { 'lines' => lines, 'subtotal' => total, 'contingency' => cont, 'total' => (total + cont).round(2),
        'by_basis' => basis, 'unpriced' => lines.count { |l| l['rate'].nil? }, 'sheet' => sheet, 'materials' => materials(sums) }
    end

    def materials(sums)
      need = Hash.new(0.0)
      sums.each { |(code, _), q| (MATERIALS[code] || []).each { |n, u, k| need[[n, u]] += q * k } }
      need.map { |(n, u), q| { 'name' => n, 'unit' => u, 'qty' => q.round(2) } }.sort_by { |m| m['name'] }
    end

    def elements(records)
      records.group_by { |r| r[:key] }.map do |key, rs|
        first = rs.first
        { 'key' => key, 'name' => first[:name], 'tag' => first[:tag], 'material' => first[:material].to_s,
          'type' => first[:type], 'source' => first[:source], 'count' => rs.length,
          'volume' => rs.map { |r| r[:volume] }.inject(:+).round(3), 'area' => rs.map { |r| r[:face] }.inject(:+).round(3),
          'bad' => rs.count { |r| !r[:solid] && VOLUME_TYPES.include?(r[:type]) } }
      end.sort_by { |e| [e['type'] ? 1 : 0, e['source'] == 'Shape guess' ? 0 : 1, e['name'].to_s] }
    end

    def checks(records, hidden)
      out = []
      records.each do |r|
        if r[:type].nil?
          out << { 'level' => 'error', 'key' => r[:key], 'name' => r[:name], 'text' => 'Not in the bill: no type assigned. Pick one on the Elements tab.' }
        elsif !r[:solid] && VOLUME_TYPES.include?(r[:type])
          out << { 'level' => 'error', 'key' => r[:key], 'name' => r[:name], 'text' => "Not in the bill: volume cannot be measured, #{r[:why]}." }
        end
      end
      overlaps(records).each { |o| out << o }
      out << { 'level' => 'info', 'key' => nil, 'name' => 'Hidden objects', 'text' => "#{hidden} hidden objects were left out." } if hidden > 0
      grouped = out.group_by { |c| [c['key'], c['text']] }
      grouped.map { |_, cs| cs.first.merge('count' => cs.length) }
    end

    # Two box-shaped solids sharing space means that space is billed twice.
    def overlaps(records)
      boxes = records.select do |r|
        next false unless r[:solid] && r[:lo] && VOLUME_TYPES.include?(r[:type])
        size = (0..2).map { |i| r[:hi][i] - r[:lo][i] }.inject(:*)
        size > 0 && r[:volume] / size > 0.98
      end
      boxes = boxes.sort_by { |r| r[:lo][0] }
      out = []
      boxes.each_with_index do |a, i|
        (i + 1...boxes.length).each do |j|
          b = boxes[j]
          break if b[:lo][0] >= a[:hi][0]
          shared = (0..2).map { |k| [a[:hi][k], b[:hi][k]].min - [a[:lo][k], b[:lo][k]].max }
          next if shared.any? { |x| x <= 0.001 }
          vol = shared.inject(:*)
          next if vol < 0.001
          out << { 'level' => 'warn', 'key' => a[:key], 'name' => "#{a[:name]} / #{b[:name]}",
                   'text' => format('Overlap of %.3f cum is counted twice. Trim one of them.', vol) }
          return out if out.length >= 200
        end
      end
      out
    end
  end
end

# Runs inside SketchUp: SketchUp.exe -RubyStartup test/in_sketchup.rb
# Builds shapes with hand-calculated quantities and compares. Writes test/out/.
require 'json'
require 'fileutils'

module ModelBOQTest
  OUT = File.join(File.dirname(__FILE__), 'out')
  M = 1.0 / 0.0254

  module_function

  def progress
    File.write(File.join(OUT, 'progress.txt'), @log.join("\n"))
  end

  def near(name, got, want, tol = 1e-6)
    ok = got.is_a?(Numeric) && (got - want).abs <= tol
    @log << "#{ok ? 'PASS' : 'FAIL'}  #{name}: got #{got.inspect}, expected #{want}"
  end

  def same(name, got, want)
    @log << "#{got == want ? 'PASS' : 'FAIL'}  #{name}: got #{got.inspect}, expected #{want.inspect}"
  end

  def box(ents, w, d, h, x = 0, y = 0, z = 0)
    pts = [[0, 0], [w, 0], [w, d], [0, d]].map { |a, b| Geom::Point3d.new((x + a) * M, (y + b) * M, z * M) }
    f = ents.add_face(pts)
    f.reverse! if f.normal.z < 0
    f.pushpull(h * M)
  end

  def group(ents, name, w, d, h, x = 0, y = 0, z = 0)
    g = ents.add_group
    box(g.entities, w, d, h)
    g.name = name
    g.transformation = Geom::Transformation.new([x * M, y * M, z * M])
    g
  end

  def fresh
    m = Sketchup.active_model
    m.commit_operation if @open
    m.start_operation('Model BOQ test', true)
    @open = true
    m.close_active while m.active_path
    m.entities.clear!
    m.definitions.purge_unused
    progress
    m.attribute_dictionaries.delete('ModelBOQ') if m.attribute_dictionary('ModelBOQ')
    m
  end

  def take(m, opts = {})
    ModelBOQ::Takeoff.new(m, opts).run.records
  end

  def qty(recs, code, basis = 'Measured')
    items = JSON.parse(File.read(File.join(ModelBOQ::DIR, 'data', 'rates.json'), :encoding => 'UTF-8'))['items']
    b = ModelBOQ::Costing.bill(recs, items, ModelBOQ::Costing::DEFAULTS, 100, {})
    l = b['lines'].find { |x| x['code'] == code && x['basis'] == basis }
    l && l['qty']
  end

  def run
    @log = []
    m = fresh
    e = m.entities

    # 1. Wall 5.0 x 0.23 x 3.0 with a 1.2 x 1.5 opening cut through
    g = group(e, 'Wall 1', 5, 0.23, 3)
    f = g.entities.grep(Sketchup::Face).find { |x| x.normal.y.abs > 0.9 && x.vertices.all? { |v| v.position.y.abs < 1e-6 } }
    pts = [[1, 1], [2.2, 1], [2.2, 2.5], [1, 2.5]].map { |a, b| Geom::Point3d.new(a * M, 0, b * M) }
    hole = g.entities.add_face(pts)
    hole.pushpull(-0.23 * M * (hole.normal.y < 0 ? 1 : -1))
    r = take(m).first
    near 'wall with opening: volume', r[:volume], (15 - 1.8) * 0.23
    near 'wall with opening: vertical faces incl. reveals', r[:vert], 2 * (15 - 1.8) + 2 * 0.23 * 3 + 2 * 1.5 * 0.23
    same 'wall is brick by name', r[:type], 'wall_brick'
    same 'wall is solid', r[:solid], true
    near 'brick quantity on bill', qty([r], 'BRK'), 3.036

    # 2. Scaled, rotated and mirrored copies
    m = fresh
    g = group(m.entities, 'Column', 0.3, 0.4, 3)
    g.transform!(Geom::Transformation.scaling(ORIGIN, 2, 1, 1.5))
    r = take(m).first
    near 'scaled column: volume', r[:volume], 0.6 * 0.4 * 4.5
    near 'scaled column: formwork', r[:vert], 2 * (0.6 + 0.4) * 4.5
    g.transform!(Geom::Transformation.rotation(ORIGIN, Z_AXIS, 0.5))
    r = take(m).first
    near 'rotated column: volume', r[:volume], 0.6 * 0.4 * 4.5
    near 'rotated column: own width kept', r[:dims][0], 0.6
    g.transform!(Geom::Transformation.scaling(ORIGIN, -1, 1, 1))
    r = take(m).first
    near 'mirrored column: volume', r[:volume], 0.6 * 0.4 * 4.5
    g.transform!(Geom::Transformation.scaling(ORIGIN, 0.5))
    near 'uniformly scaled column: volume', take(m).first[:volume], 0.6 * 0.4 * 4.5 / 8

    # 3. Mirrored slab must keep top and bottom the right way round
    m = fresh
    g = group(m.entities, 'Slab', 4, 3, 0.15)
    top = g.entities.grep(Sketchup::Face).max_by { |x| x.bounds.max.z + x.bounds.min.z }
    mat = m.materials['Vitrified Tile'] || m.materials.add('Vitrified Tile')
    top.material = mat
    g.transform!(Geom::Transformation.scaling(ORIGIN, 1, 1, -1))
    g.transform!(Geom::Transformation.scaling(ORIGIN, 1, 1, -1))
    g.transform!(Geom::Transformation.scaling(ORIGIN, -1, 1, 1))
    r = take(m)
    near 'slab: volume', r[0][:volume], 1.8
    near 'slab: formwork', qty(r, 'FWS', 'Derived'), 12.0
    near 'slab: tile painted on top face', qty(r, 'VIT'), 12.0
    near 'slab: steel allowance', qty(r, 'TMT', 'Allowance'), 162.0

    # 4. Nested components, repeated
    m = fresh
    d = m.definitions.add('Beam Unit')
    box(d.entities, 4, 0.23, 0.45)
    h = m.definitions.add('Bay')
    3.times { |i| h.entities.add_instance(d, Geom::Transformation.new([0, i * 3 * M, 0])) }
    2.times { |i| m.entities.add_instance(h, Geom::Transformation.new([i * 10 * M, 0, 0])) }
    r = take(m)
    same 'nested beams: count', r.length, 6
    near 'nested beams: concrete', qty(r, 'RCC25S'), (6 * 4 * 0.23 * 0.45).round(3)

    # 5. Faces turned inside out, void inside, open box, loose geometry
    m = fresh
    g = group(m.entities, 'Footing', 1.5, 1.5, 0.5)
    g.entities.grep(Sketchup::Face).first(3).each(&:reverse!)
    near 'reversed faces: volume', take(m).first[:volume], 1.125
    near 'reversed faces: footing sides', take(m).first[:vert], 3.0
    m = fresh
    g = group(m.entities, 'Column', 1, 1, 3)
    before = g.entities.to_a
    box(g.entities, 0.4, 0.4, 2, 0.3, 0.3, 0.5)
    (g.entities.grep(Sketchup::Face) - before).each(&:reverse!)
    r = take(m)
    same 'hollow column: one object', r.length, 1
    near 'hollow column: volume', r[0][:volume], 3.0 - 0.32
    m = fresh
    g = group(m.entities, 'Wall', 3, 0.2, 3)
    g.entities.grep(Sketchup::Face).first.erase!
    r = take(m)
    same 'open wall: flagged not solid', r[0][:solid], false
    same 'open wall: not billed', qty(r, 'BRK'), nil
    same 'open wall: reported', ModelBOQ::Costing.checks(r, 0).first['level'], 'error'
    m = fresh
    box(m.entities, 5, 4, 0.15)
    box(m.entities, 0.3, 0.3, 3, 8, 0, 0)
    r = take(m)
    same 'loose geometry split and guessed', r.map { |x| x[:type] }.sort, %w[column slab]
    same 'guess is labelled', r[0][:source], 'Shape guess'

    # 6. Door, window, storey names, overrides, hidden, overlap, half brick, curve
    m = fresh
    g = m.entities.add_group
    g.name = 'Ground Floor'
    group(g.entities, 'Door D1', 0.9, 0.05, 2.1)
    group(g.entities, 'Window', 1.2, 0.1, 1.5, 3)
    group(g.entities, 'Group', 6, 0.115, 3, 0, 5)
    r = take(m)
    near 'door area', qty(r, 'DOR'), 1.89
    near 'glazing area', qty(r, 'GLZ'), 1.8
    same 'storey name is not a slab', r.map { |x| x[:type] }.include?('slab'), false
    near 'half brick wall, sqm', qty(r, 'BRH'), 6.115 * 3
    m = fresh
    group(m.entities, 'Beam', 4, 0.3, 0.5)
    group(m.entities, 'Column', 0.3, 0.3, 3)
    r = take(m)
    near 'overlap found', ModelBOQ::Costing.overlaps(r).first['text'][/[\d.]+/].to_f, 0.045
    r[0][:entity].hidden = true
    same 'hidden object left out', take(m).length, 1
    m = fresh
    group(m.entities, 'Mystery', 0.5, 0.5, 0.5)
    r = take(m)
    same 'unknown stays unassigned', r[0][:type], nil
    same 'your type wins', take(m, :overrides => { r[0][:key] => 'pcc' })[0][:type], 'pcc'
    m = fresh
    g = m.entities.add_group
    g.name = 'Column round'
    face = g.entities.add_face(g.entities.add_circle(ORIGIN, Z_AXIS, 0.25 * M, 96))
    face.pushpull((face.normal.z > 0 ? 3 : -3) * M)
    want = 0.5 * 96 * 0.0625 * Math.sin(2 * Math::PI / 96) * 3
    near 'round column vs polygon', take(m).first[:volume], want
    @log << "INFO  round column vs true circle: #{((1 - want / (Math::PI * 0.0625 * 3)) * 100).round(3)}% low with 96 sides"

    # 7. Component that cuts an opening in a face: is the hole deducted?
    m = fresh
    wall = m.entities.add_face([0, 0, 0], [4 * M, 0, 0], [4 * M, 0, 3 * M], [0, 0, 3 * M])
    w = m.definitions.add('Window cut')
    w.entities.add_face([0, 0, 0], [M, 0, 0], [M, M, 0], [0, M, 0])
    w.behavior.is2d = true
    w.behavior.cuts_opening = true
    w.behavior.snapto = SnapTo_Vertical
    inst = m.entities.add_instance(w, Geom::Transformation.axes(Geom::Point3d.new(M, 0, M), X_AXIS, Z_AXIS, Y_AXIS.reverse))
    inst.glued_to = wall
    @log << "INFO  cutting component: face.area #{(wall.area * 0.0254**2).round(4)}, mesh area #{(ModelBOQ::Measure.len(ModelBOQ::Measure.face_geometry(wall)[1]) * 0.0254**2).round(4)} (gross 12, net 11)"

    # 8. A small house for costing, export and the window
    m = fresh
    house(m)
    app = ModelBOQ::App.new(m)
    app.handle('location', 'name' => 'Lucknow')
    p = app.payload
    brk = p['bill']['lines'].find { |l| l['code'] == 'BRK' }
    near 'Lucknow brick rate = 9105.95 x 1.05', brk['rate'], 9561.25, 0.001
    near 'amount = quantity x rate', brk['amount'], (brk['qty'] * brk['rate']).round(2), 0.001
    near 'total = sum of amounts', p['bill']['total'], p['bill']['lines'].map { |l| l['amount'].to_f }.inject(:+), 0.01
    File.write(File.join(OUT, 'payload.json'), JSON.generate(p))
    app.export_xlsx(File.join(OUT, 'house.xlsx'))
    app.export_rates(File.join(OUT, 'rates.csv'))
    same 'rate list opens again', ModelBOQ::Export.parse_csv(File.read(File.join(OUT, 'rates.csv'), :encoding => 'UTF-8')).length, p['rates'].length + 1

    # 9. Speed: 1000 repeated objects
    m = fresh
    d = m.definitions.add('Column fast')
    box(d.entities, 0.3, 0.3, 3)
    1000.times { |i| m.entities.add_instance(d, Geom::Transformation.new([(i % 100) * M, (i / 100) * M, 0])) }
    t = Time.now
    n = take(m).length
    @log << "INFO  #{n} objects measured in #{(Time.now - t).round(2)} s"
  rescue StandardError => ex
    @log << "FAIL  crashed: #{ex.class} #{ex.message}\n#{ex.backtrace.first(6).join("\n")}"
  ensure
    m = fresh
    house(m)
    m.commit_operation
    @open = false
    FileUtils.mkdir_p(OUT)
    File.write(File.join(OUT, 'result.txt'), (["SketchUp #{Sketchup.version}, Ruby #{RUBY_VERSION}"] + @log + ['DONE']).join("\n"))
  end

  def house(m)
    e = m.entities
    [[0, 0], [5.7, 0], [0, 3.7], [5.7, 3.7]].each do |x, y|
      group(e, 'Footing', 1.2, 1.2, 0.4, x - 0.45, y - 0.45, -1.5)
      group(e, 'Column', 0.3, 0.3, 4.1, x, y, -1.1)
    end
    group(e, 'External Wall', 5.4, 0.23, 3, 0.3, 0.035)
    group(e, 'External Wall', 5.4, 0.23, 3, 0.3, 3.735)
    group(e, 'Partition', 0.115, 3.4, 3, 2.5, 0.3)
    s = group(e, 'Roof Slab', 6.6, 4.6, 0.15, -0.3, -0.3, 3)
    group(e, 'Door', 0.9, 0.05, 2.1, 8, 0)
    group(e, 'Window', 1.2, 0.05, 1.2, 8, 1)
    group(e, 'Sofa', 2, 0.9, 0.8, 8, 3)
    g = group(e, 'Wall broken', 3, 0.23, 3, 12, 0)
    g.entities.grep(Sketchup::Face).first.erase!
    group(e, 'Mystery', 0.5, 0.5, 0.5, 12, 3)
    s
  end
end

FileUtils.mkdir_p(ModelBOQTest::OUT)
UI.start_timer(3, false) do
  begin
    load File.join(File.dirname(__FILE__), '..', 'src', 'model_boq.rb') unless defined?(ModelBOQ::App)
    Sketchup.require(File.join(File.dirname(__FILE__), '..', 'src', 'model_boq', 'main')) unless defined?(ModelBOQ::App)
    ModelBOQTest.run
    ModelBOQ.open_window
  rescue Exception => ex # rubocop:disable Lint/RescueException
    File.write(File.join(ModelBOQTest::OUT, 'result.txt'), "FAIL load #{ex.class} #{ex.message}\n#{ex.backtrace.first(8).join("\n")}\nDONE")
  end
end

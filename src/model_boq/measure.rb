# Geometry measurement. SketchUp stores inches; every result here is metric.
#
# Each definition is analysed once, in local coordinates, into "shells"
# (connected sets of faces). An instance only needs its matrix applied:
# volumes scale by the determinant, area vectors by the cofactor matrix.
# Both are exact, including for scaled, skewed and mirrored instances.
module ModelBOQ
  module Measure
    IN = 0.0254
    IN2 = IN * IN
    IN3 = IN * IN * IN
    IDENTITY = [1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0, 0, 0, 0, 0, 1.0].freeze

    Shell = Struct.new(:faces, :solid, :volume, :min, :max, :why)
    # vec = area vector (points outward for solids), mat = material name or nil
    FaceRec = Struct.new(:vec, :mat)

    module_function

    def cross(a, b)
      [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
    end

    def dot(a, b)
      a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
    end

    def len(a)
      Math.sqrt(dot(a, a))
    end

    # Triangles of a face and its area vector, both following face.normal.
    def face_geometry(face)
      mesh = face.mesh(0)
      pts = mesh.points.map { |p| [p.x.to_f, p.y.to_f, p.z.to_f] }
      tris = []
      vec = [0.0, 0.0, 0.0]
      mesh.polygons.each do |poly|
        a, b, c = poly.first(3).map { |i| pts[i.abs - 1] }
        n = cross([b[0] - a[0], b[1] - a[1], b[2] - a[2]], [c[0] - a[0], c[1] - a[1], c[2] - a[2]])
        3.times { |i| vec[i] += n[i] / 2.0 }
        tris << [a, b, c]
      end
      nrm = face.normal
      if dot(vec, [nrm.x.to_f, nrm.y.to_f, nrm.z.to_f]) < 0
        vec = vec.map(&:-@)
        tris = tris.map { |a, b, c| [a, c, b] }
      end
      [tris, vec, pts]
    end

    def material_name(face)
      m = face.material || face.back_material
      m ? m.display_name : nil
    end

    # Splits the loose faces of an entities collection into shells.
    def shells(entities)
      faces = entities.grep(Sketchup::Face)
      seen = {}
      result = []
      faces.each do |start|
        next if seen[start]
        seen[start] = 1
        queue = [start]
        members = []
        why = nil
        until queue.empty?
          f = queue.shift
          members << f
          f.edges.each do |e|
            around = e.faces
            if around.length == 1
              why ||= 'open edge (a face is missing)'
            elsif around.length > 2
              why ||= 'internal or overlapping face'
            end
            around.each do |g|
              next if g == f || seen[g]
              # Neighbours agree when they run along the shared edge in opposite directions.
              agree = e.reversed_in?(f) != e.reversed_in?(g)
              seen[g] = agree ? seen[f] : -seen[f]
              queue << g
            end
          end
        end
        result << build_shell(members, seen, why)
      end
      merge_cavities(result)
    end

    def build_shell(members, signs, why)
      vol = 0.0
      raw = 0.0
      min = [Float::INFINITY] * 3
      max = [-Float::INFINITY] * 3
      ref = nil
      recs = members.map do |f|
        tris, vec, pts = face_geometry(f)
        ref ||= pts.first
        pts.each { |p| 3.times { |i| min[i] = p[i] if p[i] < min[i]; max[i] = p[i] if p[i] > max[i] } }
        s = signs[f]
        tris.each do |tri|
          a, b, c = tri.map { |p| [p[0] - ref[0], p[1] - ref[1], p[2] - ref[2]] }
          v = dot(a, cross(b, c)) / 6.0
          raw += v
          vol += v * s
        end
        [vec, s, material_name(f)]
      end
      solid = why.nil? && vol.abs > 1e-6
      why ||= 'no enclosed volume' unless solid
      flip = vol < 0 ? -1 : 1
      out = recs.map { |vec, s, m| FaceRec.new(solid ? vec.map { |x| x * s * flip } : vec, m) }
      sh = Shell.new(out, solid, vol.abs, min, max, why)
      [sh, raw < 0]
    end

    # A closed shell inside another whose faces point inward is a void, not a second solid.
    def merge_cavities(pairs)
      voids, bodies = pairs.partition do |sh, inward|
        sh.solid && inward && pairs.any? { |o, _| !o.equal?(sh) && o.solid && inside?(sh, o) }
      end
      voids.each do |sh, _|
        host = bodies.map(&:first).select { |o| o.solid && inside?(sh, o) }.min_by(&:volume)
        next unless host
        host.volume -= sh.volume
        host.faces.concat(sh.faces.map { |f| FaceRec.new(f.vec.map(&:-@), f.mat) })
      end
      bodies.map(&:first)
    end

    def inside?(a, b)
      (0..2).all? { |i| a.min[i] >= b.min[i] - 1e-6 && a.max[i] <= b.max[i] + 1e-6 } && a.volume < b.volume
    end

    def linear(tr)
      a = tr.to_a.map(&:to_f)
      w = a[15].zero? ? 1.0 : a[15]
      [[a[0] / w, a[1] / w, a[2] / w], [a[4] / w, a[5] / w, a[6] / w], [a[8] / w, a[9] / w, a[10] / w],
       [a[12] / w, a[13] / w, a[14] / w]]
    end

    # Applies an instance matrix to a shell and returns metric quantities.
    def quantities(shell, tr)
      cx, cy, cz, o = linear(tr)
      cof = [cross(cy, cz), cross(cz, cx), cross(cx, cy)]
      det = dot(cx, cof[0])
      sgn = det < 0 ? -1.0 : 1.0
      top = bottom = vert = total = 0.0
      dirs = Hash.new(0.0)
      mats = {}
      shell.faces.each do |f|
        v = f.vec
        w = (0..2).map { |i| (cof[0][i] * v[0] + cof[1][i] * v[1] + cof[2][i] * v[2]) * sgn }
        l = len(w)
        next if l < 1e-9
        area = l * IN2
        n = w.map { |x| x / l }
        total += area
        kind = if n[2] > 0.1 then :top elsif n[2] < -0.1 then :bottom else :vert end
        case kind
        when :top then top += area
        when :bottom then bottom += area
        else vert += area
        end
        dirs[n.map { |x| x.round(2) + 0.0 }] += area
        slot = (mats[f.mat] ||= { :top => 0.0, :bottom => 0.0, :vert => 0.0 })
        slot[kind] += area
      end
      main_dir, main = dirs.max_by { |_, a| a } || [[0, 0, 1], 0.0]
      opposite = dirs[main_dir.map { |x| -x + 0.0 }]
      corners = [0, 1].product([0, 1], [0, 1]).map do |i, j, k|
        p = [i.zero? ? shell.min[0] : shell.max[0], j.zero? ? shell.min[1] : shell.max[1], k.zero? ? shell.min[2] : shell.max[2]]
        (0..2).map { |q| (cx[q] * p[0] + cy[q] * p[1] + cz[q] * p[2] + o[q]) * IN }
      end
      lo = (0..2).map { |i| corners.map { |c| c[i] }.min }
      hi = (0..2).map { |i| corners.map { |c| c[i] }.max }
      { :solid => shell.solid, :why => shell.why,
        :volume => shell.solid ? shell.volume * det.abs * IN3 : 0.0,
        :total => total, :top => top, :bottom => bottom, :vert => vert,
        :face => sheet_area(shell.solid, total, main, opposite), :plan => [top, bottom].max,
        :main => main, :mats => mats, :lo => lo, :hi => hi,
        :dims => box_dims(shell.min, shell.max, tr) }
    end

    # One-sided area of a panel, sheet or slab-like thing.
    def sheet_area(solid, total, main, opposite)
      return 0.0 if total <= 0
      flat = main / total > 0.4
      return flat ? main : total / 2.0 if solid || opposite >= main * 0.5
      total
    end

    # [horizontal, horizontal, height] in metres. Uses the object's own axes when
    # it stands upright, so objects rotated on plan keep their true width.
    def box_dims(min, max, tr)
      cx, cy, cz, = linear(tr)
      size = (0..2).map { |i| max[i] - min[i] }
      axes = [[cx, size[0]], [cy, size[1]], [cz, size[2]]]
      up = axes.index { |c, _| len(c) > 0 && c[2].abs / len(c) > 0.999 }
      if up
        h = axes.delete_at(up)
        return (axes + [h]).map { |c, s| len(c) * s * IN }
      end
      (0..2).map { |q| axes.map { |c, s| (c[q] * s).abs }.inject(:+) * IN }
    end
  end
end

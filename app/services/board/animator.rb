require "digest"
require "fileutils"
require "open3"

module Board
  # Turns the board into pictures: a still of a scene's finished board for the storyboard, and the
  # scene's clip for the render, each piece drawn in on its cue word and the camera scrolling to a
  # new page when the writing moves to one. Frames are SVG, made into PNGs by rsvg-convert (librsvg)
  # and joined by ffmpeg. All local: a board costs nothing to draw.
  class Animator
    class Error < StandardError; end

    # Drawing states change at most this often; the clip itself is at the render's frame rate.
    STATES_PER_SECOND = 15
    SCROLL_SECONDS = 0.6
    THREADS = [ Etc.nprocessors - 1, 1 ].max.clamp(1, 8)
    RSVG = ENV.fetch("RSVG_BIN", "rsvg-convert")

    def initialize(layout, ffmpeg: nil)
      @layout = layout
      @ffmpeg = ffmpeg
    end

    # The scene's board when it's finished, as a PNG.
    def still(scene_index, path)
      svg = frame(@layout.before_scene(scene_index + 1).map { |piece| [ piece, 1.0 ] }, @layout.page_after(scene_index) * @layout.board_height)
      render([ svg ], [ path ])
      path
    end

    # The scene's clip: frames at fps, each piece starting at its time in starts (seconds from the
    # scene's start, Board::Cues), as an MP4 at output_path.
    def clip(scene_index, starts, frames, fps, output_path)
      earlier = @layout.before_scene(scene_index)
      own = @layout.for_scene(scene_index)
      from_page = scene_index.zero? ? (own.first&.page || 0) : @layout.page_after(scene_index - 1)
      moves = camera_moves(own, starts, from_page)

      dir = "#{output_path}-frames"
      FileUtils.mkdir_p(dir)
      states = {}
      paths = Array.new(frames) do |n|
        t = (n * STATES_PER_SECOND / fps).floor.to_f / STATES_PER_SECOND
        drawn = earlier.map { |piece| [ piece, 1.0 ] } +
                own.each_with_index.filter_map { |piece, i| [ piece, progress(t, starts[i], piece.duration) ] if t >= starts[i] }
        svg = frame(drawn, camera(t, moves, from_page))
        states[svg] ||= File.join(dir, "s#{states.size}.png")
      end
      ConcurrentWork.map(states.to_a, threads: THREADS) { |svg, path| render([ svg ], [ path ]) }.each { |outcome| raise outcome.error if outcome.error }
      paths.each_with_index { |path, n| File.link(path, File.join(dir, format("f%05d.png", n))) }
      (@ffmpeg || Media::Ffmpeg.new(width: @layout.width, height: @layout.height)).frames_clip(File.join(dir, "f%05d.png"), frames, output_path, fps: fps)
      output_path
    ensure
      FileUtils.rm_rf(dir) if dir
    end

    private
      def progress(t, start, duration)
        duration.positive? ? ((t - start) / duration).clamp(0.0, 1.0) : 1.0
      end

      # [[time, from page, to page]]: the camera moves to a piece's page just before it's drawn, so the
      # board is never blank while the narration gets to it (a new page, or back to the grid's page).
      def camera_moves(pieces, starts, page)
        pieces.each_with_index.filter_map do |piece, i|
          next if piece.page == page

          move = [ [ starts[i] - SCROLL_SECONDS, 0 ].max, page, piece.page ]
          page = piece.page
          move
        end
      end

      def camera(t, moves, page)
        y = page * @layout.board_height.to_f
        moves.each do |at, from, to|
          break if t < at

          f = ((t - at) / SCROLL_SECONDS).clamp(0.0, 1.0)
          f = f * f * (3 - 2 * f)
          y = (from + (to - from) * f) * @layout.board_height.to_f
        end
        y
      end

      # The board at one moment: only the pages in view are drawn.
      def frame(drawn, camera_y)
        height = @layout.board_height
        visible = drawn.select { |piece, _| (piece.page * height - camera_y).abs < height }
        body = visible.map { |piece, p| piece.svg(p) }.join
        %(<svg xmlns="http://www.w3.org/2000/svg" width="#{@layout.width}" height="#{@layout.height}" ) +
          %(viewBox="0 0 #{@layout.board_width} #{height}">) +
          %(<rect width="100%" height="100%" fill="#{Drawing::BACKGROUND}"/>) +
          %(<g transform="translate(0 #{(-camera_y).round(1)})">#{body}</g></svg>)
      end

      def render(svgs, paths)
        svgs.zip(paths).each do |svg, path|
          source = "#{path}.svg"
          File.write(source, svg)
          _out, error, status = Open3.capture3(Fonts.env, RSVG, source, "-o", path)
          File.delete(source)
          raise Error, "rsvg-convert failed: #{error.strip.lines.last}" unless status.success?
        end
      rescue Errno::ENOENT
        raise Error, "rsvg-convert is missing: install librsvg (brew install librsvg, apt-get install librsvg2-bin)."
      end
  end
end

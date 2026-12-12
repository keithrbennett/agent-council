#!/usr/bin/env ruby
# frozen_string_literal: true

# Writes the generated SVGs in images/:
# - logo.svg
# - banner.svg, for the README: the logo, name, and tagline on a panel
# - social-preview.svg, the same at the size of GitHub's social preview
#
# `rake images` runs this if it or lettering.yml has changed, and
# export_pngs.rb for any PNG older than its SVG: social-preview.png, and
# icon.png, whose SVG is edited by hand. The icon is for places too small for
# the logo, such as an avatar; nothing in the repository uses it.
# After a change to social-preview.png, upload it in the repository's
# settings on GitHub.
#
# In the logo, the consolidator's center is the origin. The other agents are
# placed around it so that every connecting line has the same length and the
# same clearance from the figures at both ends.

require 'yaml'

IMAGES_DIR = File.expand_path('../../images', __dir__)
LETTERING = YAML.load_file(File.join(__dir__, 'lettering.yml')).freeze

PEOPLE_COLOR = '#312E81'
CONSOLIDATOR_COLOR = '#F59E0B'
# Each analyst's color, and its direction from the consolidator in degrees
# (0 is right, and y points down).
ANALYSTS = { '#14958A' => -80, '#F44454' => -47, '#8B5CF6' => 0, '#0B81C8' => 47, '#1CB880' => 80 }.freeze

LINE_LENGTH = 82
LINE_WIDTH = 12
CLEARANCE = 15 # between a line's tip and a figure
MARGIN = 40

PANEL_WIDTH = 1280
PANEL_COLOR = '#1E1B4B'
NAME_COLOR = '#E0E7FF'
TAGLINE_COLOR = '#CBD5E1'
# The logo's colors that are too dark for the panel, and what replaces them.
PANEL_COLORS = {
  PEOPLE_COLOR => '#BEF264', '#14958A' => '#2DB5A8', '#8B5CF6' => '#A78BFA', '#0B81C8' => '#38A3E8'
}.freeze

# One decimal place at most.
def num(value) = value.round(1).to_s.delete_suffix('.0')

def circle(cx, cy, r)
  "M#{num(cx - r)} #{num cy}a#{r} #{r} 0 1 0 #{num(2 * r)} 0a#{r} #{r} 0 1 0 -#{num(2 * r)} 0Z"
end

def line(path, color, width)
  %(<path d="#{path}" stroke="#{color}" stroke-width="#{width}" stroke-linecap="round"/>)
end

# An arm and hand, with its corners rounded by the stroke.
def arm(path, color)
  %(<path d="#{path}" fill="#{color}" stroke="#{color}" stroke-width="11" stroke-linejoin="round"/>)
end

# An agent. All of them are the same size, the consolidator included.
module Robot
  HEAD = 70
  HEAD_RADIUS = 14
  ANTENNA = 22
  WIDTH = 100
  SHOULDER_RADIUS = 14
  BOTTOM = 68 # from the center, which is halfway down the head and body
  TOP = -BOTTOM
  BODY_TOP = 10

  EYES = circle(-16, -39, 9) + circle(16, -39, 9)
  MOUTH = 'M-12 -19h24v7h-24Z'

  def self.svg(cx, cy, color)
    half = WIDTH / 2
    inner = HEAD - (2 * HEAD_RADIUS)
    corner = "a#{HEAD_RADIUS} #{HEAD_RADIUS} 0 0 1"
    head = "M#{-inner / 2} #{TOP}h#{inner}#{corner} 14 14v#{inner}#{corner} -14 14h-#{inner}" \
      "#{corner} -14 -14v-#{inner}#{corner} 14 -14Z"
    body = "M-#{half} #{BOTTOM}V24#{corner} 14 -14H36#{corner} 14 14V#{BOTTOM}Z"
    <<~SVG.delete("\n")
      <g fill="#{color}" transform="translate(#{num cx} #{num cy})">
      <circle cy="#{TOP - ANTENNA + 7}" r="7"/><rect x="-3" y="#{TOP - ANTENNA + 7}" width="6" height="#{ANTENNA}"/>
      <path fill-rule="evenodd" d="#{head}#{EYES}#{MOUTH}"/><path d="#{body}"/></g>
    SVG
  end

  # The distance from a point to a robot centered on the origin (0 inside it).
  def self.distance(x, y)
    [
      box_distance(x, y, 7, (TOP - ANTENNA)..TOP, 7, 0),
      box_distance(x, y, HEAD / 2, TOP..(TOP + HEAD), HEAD_RADIUS, HEAD_RADIUS),
      box_distance(x, y, WIDTH / 2, BODY_TOP..BOTTOM, SHOULDER_RADIUS, 0),
    ].min
  end

  # The distance to a box with rounded corners, centered on x = 0.
  def self.box_distance(x, y, half_width, ys, top_radius, bottom_radius)
    middle = (ys.begin + ys.end) / 2.0
    radius = y < middle ? top_radius : bottom_radius
    dx = [x.abs - (half_width - radius), 0].max
    dy = [(y - middle).abs - (((ys.end - ys.begin) / 2.0) - radius), 0].max
    [Math.hypot(dx, dy) - radius, 0].max
  end
end

# A person, holding nothing. The head is centered on the origin, and the
# facial features are cut out of it, set a little to the right so that the
# person looks toward the report.
module Person # rubocop:disable Style/OneClassPerFile
  LEFT = -65
  FEATURES = "#{circle(-9, -2, 6.5)}#{circle(23, -2, 6.5)}M-13 15Q7 46 27 15Q7 31 -13 15Z".freeze
  NECK = '<path d="M-15 40V64.7L0 84L15 64.7V40Z"/>'
  # A V-neck shirt.
  BODY = '<path d="M-65 202V114A54 54 0 0 1 -25 61.9L0 94L25 61.9A54 54 0 0 1 65 114V202Z"/>'
  # The lower edge of each hairline follows the top edge of that face.
  MAN = <<~SVG.delete("\n")
    <path d="M-59 -13C-66 -50 -42 -72 4 -70C48 -71 66 -50 59 -13Q56 -11 53.2 -14L51 -20
    C20 -20 -8 -30 -22 -46C-28 -34 -38 -26 -51 -20L-53.2 -14Q-56 -11 -59 -13Z"/>
    <ellipse cx="-48.5" cy="3" rx="7.5" ry="12" transform="rotate(-8 -48.5 3)"/>
    <ellipse cx="48.5" cy="3" rx="7.5" ry="12" transform="rotate(8 48.5 3)"/>
    <path fill-rule="evenodd" d="M-46.5 -15.5C-36 -19 -27 -26 -21 -35C-6 -21 20 -14 46.5 -15.5
    A49 49 0 1 1 -46.5 -15.5Z#{FEATURES}"/>
  SVG
  WOMAN = <<~SVG.delete("\n")
    <path d="M-60 34C-73 -40 -46 -71 2 -70C50 -71 74 -40 60 34Q54 38 46 31A55 55 0 0 0 51 -20
    C38 -24 24 -32 16 -44C0 -30 -24 -22 -51 -20A55 55 0 0 0 -46 31Q-54 38 -60 34Z"/>
    <path fill-rule="evenodd" d="M-46.5 -15.5C-22 -17 0 -23 15 -35C23 -25 34 -19 46.5 -15.5
    A49 49 0 1 1 -46.5 -15.5Z#{FEATURES}"/>
  SVG

  def self.svg(cx, cy, head)
    %(<g fill="#{PEOPLE_COLOR}" transform="translate(#{cx} #{cy})">#{head}#{NECK}#{BODY}</g>)
  end
end

# How far from a robot's center, in the direction of the unit vector, a
# line has to end to keep its clearance.
def clear_distance(ux, uy)
  distance = 400.0
  distance -= 0.05 while Robot.distance(ux * distance, uy * distance) >= CLEARANCE + (LINE_WIDTH / 2.0)
  distance
end

shapes = []
analyst_centers = ANALYSTS.map do |color, degrees|
  radians = degrees * Math::PI / 180
  ux, uy = Math.cos(radians), Math.sin(radians)
  from = clear_distance(ux, uy)
  to = from + LINE_LENGTH - LINE_WIDTH # the round ends add LINE_WIDTH
  center = to + clear_distance(-ux, -uy)
  shapes << line("M#{num(ux * from)} #{num(uy * from)}L#{num(ux * to)} #{num(uy * to)}", color, LINE_WIDTH)
  shapes << Robot.svg(ux * center, uy * center, color)
  [ux * center, uy * center]
end

# The report.
shapes << (%(<rect x="-214" y="-76" width="86" height="112" rx="5" ) +
  %(stroke="#{CONSOLIDATOR_COLOR}" stroke-width="10"/>))
shapes << line('M-192 -46H-150M-192 -23H-150M-192 0H-166', CONSOLIDATOR_COLOR, 8)

shapes << Robot.svg(0, 0, CONSOLIDATOR_COLOR)
shapes << arm('M-40 22L-82 26L-122 28L-146 36L-124 45L-74 45L-40 44Z', CONSOLIDATOR_COLOR)

# The people, on the consolidator's base line. The woman takes the report.
man_x, woman_x, people_y = -500, -352, -134
shapes << Person.svg(man_x, people_y, Person::MAN)
shapes << Person.svg(woman_x, people_y, Person::WOMAN)
shapes << arm('M-308 -40L-264 22L-220 29L-176 32L-212 48L-272 46L-308 4Z', PEOPLE_COLOR)
shapes << line('M-224 32L-205 13', PEOPLE_COLOR, 13) # her thumb

left = man_x + Person::LEFT - MARGIN
right = analyst_centers.map(&:first).max + (Robot::WIDTH / 2) + MARGIN
top = analyst_centers.map(&:last).min + Robot::TOP - Robot::ANTENNA - MARGIN
bottom = analyst_centers.map(&:last).max + Robot::BOTTOM + MARGIN
width = right - left
height = bottom - top
logo = shapes.join("\n  ")

def write_svg(file, view_box, title, content)
  File.write(File.join(IMAGES_DIR, file), <<~SVG)
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="#{view_box}" fill="none" role="img" aria-labelledby="t">
      <title id="t">#{title}</title>
      #{content}
    </svg>
  SVG
end

# One piece of the lettering, at a font size, with its baseline starting at x, y.
def text(key, size, x, y, color)
  transform = "translate(#{num x} #{num y}) scale(#{size / 1000.0})"
  %(<path fill="#{color}" transform="#{transform}" d="#{LETTERING.fetch(key)}"/>)
end

write_svg('logo.svg', [left, top, width, height].map { |value| num(value) }.join(' '),
  'Agent Council: five robots send their work to a sixth, which hands one report to two people', logo)

# The logo, vertically centered on a panel, and the given texts.
write_panel = ->(file, panel_height, logo_height, logo_x, texts) do
  scale = logo_height / height.to_f
  x = logo_x - (left * scale)
  y = ((panel_height - logo_height) / 2.0) - (top * scale)
  write_svg(file, "0 0 #{PANEL_WIDTH} #{panel_height}", 'Agent Council: Many agents. One report.', [
    %(<rect width="#{PANEL_WIDTH}" height="#{panel_height}" fill="#{PANEL_COLOR}"/>),
    %(<g transform="translate(#{x.round(2)} #{y.round(2)}) scale(#{scale.round(4)})">),
    logo.gsub(/#\h{6}/) { |color| PANEL_COLORS.fetch(color, color) },
    '</g>',
    *texts,
  ].join("\n  "))
end

write_panel.call('banner.svg', 400, 390, 43, [
  text('agent', 108, 537.5, 212, NAME_COLOR),
  text('council', 108, 537.5 + (LETTERING.fetch('council_offset') * 108 / 1000.0), 212, NAME_COLOR),
  text('tagline', 43, 542.5, 284, TAGLINE_COLOR),
])

write_panel.call('social-preview.svg', 640, 545, 30, [
  text('agent', 150, 705, 270, NAME_COLOR),
  text('council', 150, 705, 415, NAME_COLOR),
  text('tagline', 45, 712, 498, TAGLINE_COLOR),
])

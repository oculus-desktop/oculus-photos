/*
* Copyright (c) 2011-2013 Yorba Foundation
*
* This program is free software; you can redistribute it and/or
* modify it under the terms of the GNU Lesser General Public
* License as published by the Free Software Foundation; either
* version 2.1 of the License, or (at your option) any later version.
*
* This program is distributed in the hope that it will be useful,
* but WITHOUT ANY WARRANTY; without even the implied warranty of
* MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
* General Public License for more details.
*
* You should have received a copy of the GNU General Public
* License along with this program; if not, write to the
* Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
* Boston, MA 02110-1301 USA
*/

namespace Transitions {

public enum Direction {
    LEFT = 0,
    RIGHT = 1,

    FORWARD = LEFT,

    BACKWARD = RIGHT
}

public class Visuals : Object {
    public Gdk.Pixbuf? from_pixbuf {
        get;
        private set;
    }

    public Gdk.Rectangle from_pos {
        get;
        private set;
    }

    public Gdk.Pixbuf? to_pixbuf {
        get;
        private set;
    }

    public Gdk.Rectangle to_pos {
        get;
        private set;
    }

    public Gdk.RGBA bg_color {
        get;
        private set;
    }

    public Visuals (Gdk.Pixbuf? from_pixbuf, Gdk.Rectangle from_pos, Gdk.Pixbuf? to_pixbuf,
                    Gdk.Rectangle to_pos, Gdk.RGBA bg_color) {
        this.from_pixbuf = from_pixbuf;
        this.from_pos = from_pos;
        this.to_pixbuf = to_pixbuf;
        this.to_pos = to_pos;
        this.bg_color = bg_color;
    }
}

public class Motion : Object {
    public Direction direction {
        get;
        private set;
    }

    public int fps {
        get;
        private set;
    }

    public int duration_msec {
        get;
        private set;
    }

    public int total_frames {
        get {
            return (int) ((double) fps * ((double) duration_msec / 1000.0));
        }
    }

    public int tick_msec {
        get {
            return (int) (1000.0 / (double) fps);
        }
    }

    public Motion (Direction direction, int fps, int duration_msec) {
        this.direction = direction;
        this.fps = fps;
        this.duration_msec = duration_msec;
    }

    public double get_alpha (int frame_number) {
        return (double) frame_number / (double) total_frames;
    }
}

public abstract class Descriptor : Object {
    // Kept in settings as the chosen effect, so never changed
    public abstract unowned string get_id ();

    public abstract unowned string get_name ();

    public abstract Effect create ();
}

public interface Effect : Object {
    public abstract void get_fps (out int desired_fps, out int min_fps);

    public abstract void start (Visuals visuals, Motion motion);

    public abstract bool needs_clear_background ();

    public abstract void paint (Visuals visuals, Motion motion, Cairo.Context ctx, int width,
                                int height, int frame_number);

    public abstract void advance (Visuals visuals, Motion motion, int frame_number);

    public abstract void cancel ();
}
}

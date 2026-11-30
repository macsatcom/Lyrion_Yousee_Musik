package Plugins::Music247e::Queries;

# GraphQL documents copied from the Music Assistant music247e provider.
# SEARCH has all four sections (tracks, albums, playlists, artists) filled in.

use strict;
use warnings;

use constant SEARCH => <<'GQL';
query searchMixedSections($criterion: String!, $imageSize: Int = 512, $first: Int = 5) {
    search(criterion: $criterion) {
        tracks(first: $first) {
        items {
            id
            title
            availableToStream
            album {
                id
                title
                cover(size: $imageSize)
                genre
                label
                releaseDate
                available
                upc
                type
                share
                artist {
                    id
                    title
                    cover(size: $imageSize)
                }
                featuredArtists {
                    items {
                        id
                        title
                        cover(size: $imageSize)
                    }
                }
            }
            artist {
                id
                title
                cover(size: $imageSize)
            }
            cover(size: $imageSize)
            duration
            share
            genre
            isrc
            featuredArtists {
                items {
                    id
                    title
                    cover(size: $imageSize)
                }
            }
        }
    }
        albums(first: $first) {
    items {
        id
        title
        cover(size: $imageSize)
        genre
        label
        releaseDate
        available
        upc
        type
        share
        artist {
            id
            title
            cover(size: $imageSize)
        }
        featuredArtists {
            items {
                id
                title
                cover(size: $imageSize)
            }
        }
    }
}
        playlists(first: $first) {
    items {
        id
        title
        isOwned
        share
        cover(size: $imageSize)
        description
    }
}
        artists(first: $first) {
    items {
        id
        title
        cover(size: $imageSize)
        share
    }
}
    }
}
GQL

use constant ARTIST => <<'GQL';
query Catalog($id: ID!, $imageSize: Int = 512) {
    catalog {
        artist(id: $id) {
            id
            title
            cover(size: $imageSize)
            share
        }
    }
}
GQL

use constant ARTIST_ALBUMS => <<'GQL';
query Catalog($id: ID!, $imageSize: Int = 512, $first: Int = 50, $after: String) {
    catalog {
        artist(id: $id) {
            id
            albums(first: $first, after: $after) {
                totalCount
                pageInfo {
                    hasNextPage
                    endCursor
                }
                items {
                    id
                    title
                    cover(size: $imageSize)
                    genre
                    label
                    releaseDate
                    available
                    upc
                    type
                    share
                    artist {
                        id
                        title
                        cover(size: $imageSize)
                    }
                    featuredArtists {
                        items {
                            id
                            title
                            cover(size: $imageSize)
                        }
                    }
                }
            }
        }
    }
}
GQL

use constant ARTIST_TOPTRACKS => <<'GQL';
query Catalog($id: ID!, $imageSize: Int = 512, $first: Int = 25) {
    catalog {
        artist(id: $id) {
            id
            title
            cover(size: $imageSize)
            share
            tracks(first: $first, after: null, orderBy: POPULARITY) {
                items {
                    id
                    title
                    availableToStream
                    cover(size: $imageSize)
                    isrc
                    duration
                    label
                    artist {
                        id
                        title
                        cover(size: $imageSize)
                    }
                    featuredArtists {
                        items {
                        id
                        title
                        cover(size: $imageSize)
                        }
                    }
                    share
                    genre
                }
            }
        }
    }
}
GQL

use constant ALBUM => <<'GQL';
query Catalog($id: ID!, $imageSize: Int = 512) {
    catalog {
        album(id: $id) {
            id
            title
            tracksCount
            genre
            label
            releaseDate
            available
            upc
            type
            share
            cover(size: $imageSize)
            artist {
                id
                title
                cover(size: $imageSize)
            }
            featuredArtists {
                items {
                    id
                    title
                    cover(size: $imageSize)
                }
            }
        }
    }
}
GQL

use constant ALBUM_TRACKS => <<'GQL';
query GetAlbum($id: ID!, $imageSize: Int = 512, $first: Int = 50, $after: String) {
    catalog {
        album(id: $id) {
            id
            tracks(first: $first, after: $after) {
                items {
                    id
                    title
                    availableToStream
                    cover(size: $imageSize)
                    isrc
                    duration
                    label
                    artist {
                        id
                        title
                        cover(size: $imageSize)
                    }
                    featuredArtists {
                        items {
                        id
                        title
                        cover(size: $imageSize)
                        }
                    }
                    share
                    genre
                }
                pageInfo {
                    hasNextPage
                    endCursor
                }
            }
        }
    }
}
GQL

use constant TRACK => <<'GQL';
query getTrack($id: ID!,  $imageSize: Int = 512) {
    catalog {
        track(id: $id) {
            id
            title
            duration
            genre
            label
            releaseDate
            availableToStream
            isrc
            share
            cover(size: $imageSize)
            lyrics {
                id
            }
            album {
                id
                title
                cover(size: $imageSize)
                genre
                label
                releaseDate
                available
                upc
                type
                share
                artist {
                    id
                    title
                    cover(size: $imageSize)
                }
                featuredArtists {
                    items {
                        id
                        title
                        cover(size: $imageSize)
                    }
                }
            }
            artist {
                id
                title
                cover(size: $imageSize)
            }
            featuredArtists {
                items {
                    id
                    title
                    cover(size: $imageSize)
                }
            }
        }
    }
}
GQL

use constant PLAYLIST => <<'GQL';
query getPlaylist($id: ID!,  $imageSize: Int = 512) {
    playlists {
        playlist(id: $id) {
            id
            title
            description
            tracksCount
            createdAt
            isOwned
            share
            cover(size: $imageSize)
        }
    }
}
GQL

use constant PLAYLIST_TRACKS => <<'GQL';
query getPlaylist($id: ID!, $imageSize: Int = 512, $first: Int = 50, $after: String) {
    playlists {
        playlist(id: $id) {
            id
            tracks(first: $first, after: $after) {
                items {
                    id
                    title
                    availableToStream
                    cover(size: $imageSize)
                    isrc
                    duration
                    label
                    artist {
                        id
                        title
                        cover(size: $imageSize)
                    }
                    featuredArtists {
                        items {
                        id
                        title
                        cover(size: $imageSize)
                        }
                    }
                    share
                    genre
                }
                pageInfo {
                    hasNextPage
                    endCursor
                }
            }
        }
    }
}
GQL

use constant LIB_PLAYLIST_TRACKS => <<'GQL';
query getPlaylist($id: ID!, $imageSize: Int = 512, $first: Int = 50, $after: String) {
    playlists {
        playlist(id: $id) {
            id
            tracks(first: $first, after: $after) {
                items {
                    id
                    title
                    availableToStream
                    cover(size: $imageSize)
                    isrc
                    duration
                    label
                    album {
                        id
                        title
                        cover(size: $imageSize)
                        releaseDate
                        type
                    }
                    artist {
                        id
                        title
                        cover(size: $imageSize)
                    }
                    featuredArtists {
                        items {
                        id
                        title
                        cover(size: $imageSize)
                        }
                    }
                    share
                    genre
                }
                pageInfo {
                    hasNextPage
                    endCursor
                }
            }
        }
    }
}
GQL

use constant FAV_ARTISTS => <<'GQL';
query favoriteArtists($first: Int!, $after: String, $imageSize: Int = 512) {
    me {
        favorites {
            artists(first: $first, after: $after) {
                totalCount,
                pageInfo {
                    endCursor
                    hasNextPage
                }
                items {
                    id
                    title
                    cover(size: $imageSize)
                    share
                }
            }
        }
    }
}
GQL

use constant FAV_ALBUMS => <<'GQL';
query favoriteAlbums($first: Int!, $after: String, $imageSize: Int = 512) {
    me {
        favorites {
            albums(first: $first, after: $after) {
                totalCount,
                pageInfo {
                    endCursor
                    hasNextPage
                }
                items {
                    id
                    title
                    cover(size: $imageSize)
                    genre
                    label
                    releaseDate
                    available
                    upc
                    type
                    share
                    artist {
                        id
                        title
                        cover(size: $imageSize)
                    }
                    featuredArtists {
                        items {
                            id
                            title
                            cover(size: $imageSize)
                        }
                    }
                }
            }
        }
    }
}
GQL

use constant FAV_TRACKS => <<'GQL';
query favoriteTracks($first: Int!, $after: String, $imageSize: Int = 512) {
    me {
        favorites {
        tracks(first: $first, after: $after) {
            totalCount
            pageInfo {
                endCursor
                hasNextPage
            }
            items {
                id
                title
                availableToStream
                album {
                    id
                    title
                    cover(size: $imageSize)
                    genre
                    label
                    releaseDate
                    available
                    upc
                    type
                    share
                    artist {
                        id
                        title
                        cover(size: $imageSize)
                    }
                    featuredArtists {
                        items {
                            id
                            title
                            cover(size: $imageSize)
                        }
                    }
                }
                artist {
                    id
                    title
                    cover(size: $imageSize)
                }
                cover(size: $imageSize)
                duration
                share
                genre
                isrc
                featuredArtists {
                    items {
                        id
                        title
                        cover(size: $imageSize)
                        }
                    }
                }
            }
        }
    }
}
GQL

use constant FAV_PLAYLISTS => <<'GQL';
query favoritePlaylists($first: Int!, $after: String, $imageSize: Int = 512) {
    me {
        playlists {
            combinedPlaylists(first: $first, after: $after, orderBy: MODIFIED_DATE) {
                totalCount
                pageInfo {
                    hasNextPage
                    endCursor
                }
                items {
                    id
                    title
                    isOwned
                    share
                    cover(size: $imageSize)
                    description
                }
            }
        }
    }
}
GQL

use constant PLAYBACK => <<'GQL';
query playbackFull($id: ID!, $quality: StreamQuality!) {
    playback(trackId: $id) {
        full(quality: $quality)
    }
}
GQL

use constant REPORT_PLAYBACK => <<'GQL';
mutation reportPlayback($report: ReportPlaybackInput!) {
    reportPlayback(report: $report) {
        ok
    }
}
GQL

1;

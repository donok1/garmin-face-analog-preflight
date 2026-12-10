// Minimal libmtp uploader: mtpput <local file> <parent folder id> <remote name>
// Sends the file to the first storage of the first MTP device, with the
// storage id and parent folder set explicitly.
#include <libmtp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

int main(int argc, char **argv) {
    if (argc != 4) {
        fprintf(stderr, "usage: %s <local> <parent_id> <remote_name>\n", argv[0]);
        return 2;
    }
    struct stat st;
    if (stat(argv[1], &st) != 0) {
        perror("stat");
        return 2;
    }
    LIBMTP_Init();
    LIBMTP_mtpdevice_t *dev = LIBMTP_Get_First_Device();
    if (!dev) {
        fprintf(stderr, "no MTP device\n");
        return 1;
    }
    if (LIBMTP_Get_Storage(dev, LIBMTP_STORAGE_SORTBY_NOTSORTED) != 0 || !dev->storage) {
        fprintf(stderr, "no storage\n");
        LIBMTP_Dump_Errorstack(dev);
        return 1;
    }
    uint32_t parent = (uint32_t)strtoul(argv[2], NULL, 10);
    LIBMTP_file_t *f = LIBMTP_new_file_t();
    f->filename = strdup(argv[3]);
    f->filesize = (uint64_t)st.st_size;
    f->filetype = LIBMTP_FILETYPE_UNKNOWN;
    f->parent_id = parent;
    f->storage_id = dev->storage->id;
    printf("storage 0x%08x, parent %u, %s (%lld bytes)\n", dev->storage->id, parent, argv[3], (long long)st.st_size);
    int ret = LIBMTP_Send_File_From_File(dev, argv[1], f, NULL, NULL);
    if (ret != 0) {
        fprintf(stderr, "send failed\n");
        LIBMTP_Dump_Errorstack(dev);
    } else {
        printf("sent, new object id %u\n", f->item_id);
    }
    LIBMTP_destroy_file_t(f);
    LIBMTP_Release_Device(dev);
    return ret == 0 ? 0 : 1;
}
